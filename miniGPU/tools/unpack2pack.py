#!/usr/bin/env python3
"""
unpack2pack.py — Flatten unpacked array ports/wires in Verilog-2005/SV modules.

Problem this solves
-------------------
Open-source synthesis tools (notably yosys) do not fully support unpacked
array ports in module headers, e.g.:

    module dmem (
        input  wire [31:0] addr [0:3]   // <-- unpacked array port
    );

This tool rewrites such declarations into packed-vector equivalents:

    module dmem (
        input  wire [127:0] addr        // <-- packed 4×32 = 128 bits
    );

and all references within the module are updated:

    addr[i]         ->  addr[(i)*32 +: 32]
    addr[i][7:0]    ->  addr[(i)*32+7 : (i)*32]
    addr[i][3]      ->  addr[(i)*32+3]

Local `wire` arrays at module scope that are wholesale-connected to flattened
ports are also flattened so connections remain type-consistent. `reg` arrays
(memories, inferred correctly by yosys) are left untouched.

Scope
-----
Supported:
  - 1D unpacked arrays on module ports and on module-scope `wire` declarations
  - packed widths as literals or symbolic expressions (parameters, constants)
  - named port connections in module instantiations
  - preservation of comments and whitespace

Not supported (out of scope for this preprocessor):
  - multi-dim unpacked arrays
  - packages, classes, interfaces, structs, unions
  - `generate`-dependent port shapes
  - `reg` arrays as ports (treated as memory + left alone)
  - preprocessor directives inside port lists / declarations

Usage
-----
    python3 unpack2pack.py input.v -o output.v
    python3 unpack2pack.py input.v          # writes to stdout
    python3 unpack2pack.py -i *.v           # in-place, produces *_flat.v
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from dataclasses import dataclass, field
from typing import Optional


# =============================================================================
# 1. TOKENIZER
# =============================================================================
#
# Goal: split source into tokens while preserving whitespace and comments so
# we can round-trip the file with minimal surprise (comments, spacing, etc).
# We classify tokens coarsely; that's enough for the structural analysis we do.

# Token kinds
TK_WS           = "WS"            # whitespace (includes newlines)
TK_LINE_CMT     = "LINE_CMT"      # // ...
TK_BLOCK_CMT    = "BLOCK_CMT"     # /* ... */
TK_STRING       = "STRING"        # "..."
TK_NUMBER       = "NUMBER"        # 123, 32'hFF, 4'b01, etc.
TK_IDENT        = "IDENT"         # identifier (or keyword)
TK_PUNCT        = "PUNCT"         # single-char punctuation / operators
TK_BACKTICK     = "BACKTICK"      # `ifdef, `define (ignored semantically)


@dataclass
class Token:
    kind: str
    text: str
    pos: int          # char offset in the source (for error messages)

    def __repr__(self) -> str:
        return f"Token({self.kind}, {self.text!r})"


# Token regexes. Order matters: first match wins.
_TOKEN_REGEX = re.compile(
    r"""
    (?P<WS>         [ \t\r\n]+                                              ) |
    (?P<LINE_CMT>   //[^\n]*                                                ) |
    (?P<BLOCK_CMT>  /\* .*? \*/                                             ) |
    (?P<STRING>     " (?:[^"\\] | \\.)* "                                   ) |
    (?P<NUMBER>     \d+ ' [sS]? [bBoOdDhH] [0-9a-fA-F_xXzZ?]+
                  | '  [sS]? [bBoOdDhH] [0-9a-fA-F_xXzZ?]+
                  | \d+ (?:_\d+)* (?:\.\d+)? (?:[eE][+-]?\d+)?              ) |
    (?P<IDENT>      [A-Za-z_][A-Za-z0-9_$]*                                 ) |
    (?P<BACKTICK>   ` [A-Za-z_][A-Za-z0-9_]*                                ) |
    (?P<PUNCT>      [{}()\[\];,.=+\-*/<>!&|^~?:@#]                          )
    """,
    re.VERBOSE | re.DOTALL,
)


def tokenize(src: str) -> list[Token]:
    """Lex a Verilog source string into tokens. Raises on unrecognized input."""
    tokens: list[Token] = []
    pos = 0
    while pos < len(src):
        m = _TOKEN_REGEX.match(src, pos)
        if not m:
            # Show a short context window for debugging.
            ctx = src[pos:pos + 40].replace("\n", "\\n")
            raise SyntaxError(f"tokenizer stuck at pos {pos}: {ctx!r}")
        kind = m.lastgroup
        text = m.group()
        tokens.append(Token(kind, text, pos))
        pos = m.end()
    return tokens


def is_significant(tok: Token) -> bool:
    """True if token affects parsing semantics (not ws / comment)."""
    return tok.kind not in (TK_WS, TK_LINE_CMT, TK_BLOCK_CMT)


def render(tokens: list[Token]) -> str:
    """Concatenate token text back into source."""
    return "".join(t.text for t in tokens)


# =============================================================================
# 2. SMALL UTILITIES OVER TOKEN STREAMS
# =============================================================================

def next_sig(tokens: list[Token], i: int) -> int:
    """Return index of next significant token at or after i; len(tokens) if none."""
    while i < len(tokens) and not is_significant(tokens[i]):
        i += 1
    return i


def prev_sig(tokens: list[Token], i: int) -> int:
    """Return index of previous significant token strictly before i; -1 if none."""
    i -= 1
    while i >= 0 and not is_significant(tokens[i]):
        i -= 1
    return i


def match_balanced(tokens: list[Token], i: int, open_ch: str, close_ch: str) -> int:
    """
    tokens[i] must be the opening punctuation token. Return index of the
    matching close. Handles nested pairs. Strings/comments skipped by kind.
    """
    assert tokens[i].kind == TK_PUNCT and tokens[i].text == open_ch, (
        f"match_balanced: expected '{open_ch}' at {i}, got {tokens[i]}"
    )
    depth = 0
    j = i
    while j < len(tokens):
        t = tokens[j]
        if t.kind == TK_PUNCT:
            if t.text == open_ch:
                depth += 1
            elif t.text == close_ch:
                depth -= 1
                if depth == 0:
                    return j
        j += 1
    raise SyntaxError(f"unbalanced '{open_ch}' starting at token {i}")


def sig_text_between(tokens: list[Token], start: int, end: int) -> str:
    """Return raw source slice between tokens[start] and tokens[end-1]."""
    if start >= end:
        return ""
    return "".join(t.text for t in tokens[start:end])


# =============================================================================
# 3. STRUCTURAL SCANNER — find modules, port lists, bodies
# =============================================================================

@dataclass
class ModuleRange:
    """Token index ranges for a single `module ... endmodule` block."""
    name: str
    mod_start: int          # index of 'module' keyword
    mod_end: int            # index of 'endmodule' keyword (inclusive)
    paramlist_lp: Optional[int]   # '(' of '#(...)' parameter list, or None
    paramlist_rp: Optional[int]   # ')'
    portlist_lp: int              # '(' of port list
    portlist_rp: int              # ')' of port list
    body_start: int               # token after ';' that ends module header
    body_end: int                 # index of 'endmodule'


def find_modules(tokens: list[Token]) -> list[ModuleRange]:
    """Find every top-level `module ... endmodule` in the token stream."""
    mods: list[ModuleRange] = []
    i = 0
    while i < len(tokens):
        t = tokens[i]
        if t.kind == TK_IDENT and t.text == "module":
            mod_start = i
            # module <name>
            j = next_sig(tokens, i + 1)
            if j >= len(tokens) or tokens[j].kind != TK_IDENT:
                raise SyntaxError(f"expected module name at token {j}")
            name = tokens[j].text
            j = next_sig(tokens, j + 1)

            # optional #( ... )
            param_lp = param_rp = None
            if j < len(tokens) and tokens[j].kind == TK_PUNCT and tokens[j].text == "#":
                k = next_sig(tokens, j + 1)
                if tokens[k].kind == TK_PUNCT and tokens[k].text == "(":
                    param_lp = k
                    param_rp = match_balanced(tokens, k, "(", ")")
                    j = next_sig(tokens, param_rp + 1)

            # port list '(' ... ')'
            if j >= len(tokens) or not (tokens[j].kind == TK_PUNCT and tokens[j].text == "("):
                raise SyntaxError(f"expected '(' for port list in module {name} at token {j}")
            port_lp = j
            port_rp = match_balanced(tokens, j, "(", ")")

            # expect ';' after port list
            k = next_sig(tokens, port_rp + 1)
            if not (tokens[k].kind == TK_PUNCT and tokens[k].text == ";"):
                raise SyntaxError(f"expected ';' after port list of module {name}")
            body_start = k + 1

            # find matching endmodule
            depth = 1
            m = body_start
            mod_end = None
            while m < len(tokens):
                mt = tokens[m]
                if mt.kind == TK_IDENT:
                    if mt.text == "module":
                        depth += 1
                    elif mt.text == "endmodule":
                        depth -= 1
                        if depth == 0:
                            mod_end = m
                            break
                m += 1
            if mod_end is None:
                raise SyntaxError(f"no 'endmodule' for module {name}")

            mods.append(ModuleRange(
                name=name,
                mod_start=mod_start,
                mod_end=mod_end,
                paramlist_lp=param_lp,
                paramlist_rp=param_rp,
                portlist_lp=port_lp,
                portlist_rp=port_rp,
                body_start=body_start,
                body_end=mod_end,
            ))
            i = mod_end + 1
        else:
            i += 1
    return mods


# =============================================================================
# 4. DECLARATION PARSER — extract unpacked arrays
# =============================================================================
#
# Declarations we care about look like:
#
#   <direction>? <net_or_var>? <signed>? <packed_range>? <name> <unpacked_range> (, <name> ...)?;
#
# Examples:
#   input  wire [31:0]         addr  [0:N_LANES-1]
#   output wire [31:0]         rdata [0:N_LANES-1]
#   wire   [31:0]              lane_mem_addr [0:NUM_LANES-1];
#   input  wire                we    [0:N_LANES-1]
#   reg    [31:0]              mem   [0:DEPTH-1];   <-- IGNORED (memory)
#
# Strategy: walk the top-level commas/semicolons, split into declarations,
# parse each. Top level here means NOT inside nested brackets.
#
# We return (declaration-span-in-tokens, list-of-UnpackedSym, kind-flags).

DIRECTION_KWS = {"input", "output", "inout"}
TYPE_KWS      = {"wire", "reg", "logic", "var", "bit", "tri", "supply0", "supply1"}
DECL_LEAD_KWS = DIRECTION_KWS | TYPE_KWS | {"parameter", "localparam", "signed", "unsigned"}


@dataclass
class UnpackedSym:
    """Info about a single unpacked-array identifier.

    We keep the two sides of the range as they appear in source, left/right
    of the colon. Verilog allows both `[0:N-1]` and `[N-1:0]`; count is
    `|first - second| + 1` regardless of order.
    """
    name: str
    packed_width_expr: str    # "32", "W-1", or "" meaning scalar (width 1)
    dim_first: str            # before ':'  (e.g. "0" in [0:N-1])
    dim_second: str           # after  ':'  (e.g. "N-1" in [0:N-1])
    is_reg: bool              # if True, assume memory; do not flatten
    decl_tokens_start: int    # inclusive
    decl_tokens_end: int      # exclusive

    def count_expr(self) -> str:
        """
        Symbolic count = |first - second| + 1.
        Simplifications applied when parts are integer literals, or when
        one side is '0' (common `[0:N-1]` form: count = second + 1).
        """
        a, b = self.dim_first.strip(), self.dim_second.strip()
        # Both integer?
        try:
            ia, ib = int(a), int(b)
            return str(abs(ia - ib) + 1)
        except ValueError:
            pass
        # One side is "0": count = other + 1 (but prefer to peel "-1" off)
        def peel_minus_one(expr: str) -> Optional[str]:
            # If expr textually ends with '-1', drop it.
            s = expr.strip()
            if s.endswith("-1"):
                return s[:-2].rstrip()
            return None
        if a == "0":
            simplified = peel_minus_one(b)
            return simplified if simplified else f"(({b})+1)"
        if b == "0":
            simplified = peel_minus_one(a)
            return simplified if simplified else f"(({a})+1)"
        # Fully symbolic: emit a safe ternary.
        return (f"((({a})>=({b})) ? (({a})-({b})+1) : (({b})-({a})+1))")


def parse_range_tokens(tokens: list[Token], lbr: int) -> tuple[int, str, str]:
    """
    Given that tokens[lbr] is '[', parse a range '[HI:LO]' or '[EXPR]'.
    Returns (index_of_rbr, hi_expr_text, lo_expr_text).
    If no ':' inside (scalar index), returns (rbr, '', expr_text).
    """
    assert tokens[lbr].text == "["
    rbr = match_balanced(tokens, lbr, "[", "]")
    # Split inner on top-level ':'
    inner = tokens[lbr + 1:rbr]
    depth = 0
    split_at = None
    for idx, t in enumerate(inner):
        if t.kind == TK_PUNCT:
            if t.text in "([{":
                depth += 1
            elif t.text in ")]}":
                depth -= 1
            elif t.text == ":" and depth == 0:
                split_at = idx
                break
    if split_at is None:
        return rbr, "", "".join(t.text for t in inner).strip()
    hi = "".join(t.text for t in inner[:split_at]).strip()
    lo = "".join(t.text for t in inner[split_at + 1:]).strip()
    return rbr, hi, lo


def split_top_level(tokens: list[Token], start: int, end: int, sep: str) -> list[tuple[int, int]]:
    """
    Split tokens[start:end] into spans separated by `sep` at depth 0.
    Returns list of (span_start, span_end) where span_end is exclusive,
    pointing at the separator (or `end`).
    """
    spans = []
    depth = 0
    span_lo = start
    i = start
    while i < end:
        t = tokens[i]
        if t.kind == TK_PUNCT:
            if t.text in "([{":
                depth += 1
            elif t.text in ")]}":
                depth -= 1
            elif t.text == sep and depth == 0:
                spans.append((span_lo, i))
                span_lo = i + 1
        i += 1
    spans.append((span_lo, end))
    return spans


def parse_declaration(
    tokens: list[Token],
    decl_start: int,
    decl_end_exclusive: int,
    in_port_list: bool,
) -> list[UnpackedSym]:
    """
    Parse a single declaration (span of tokens between commas/semicolons).
    Extract zero-or-more UnpackedSym entries.

    A declaration may define multiple names, e.g. `wire [31:0] a, b [0:3];`
    Only names with an unpacked [lo:hi] suffix are recorded.
    """
    # Skip leading whitespace/comments
    i = next_sig(tokens, decl_start)
    if i >= decl_end_exclusive:
        return []

    # Consume leading kw: direction, type, signed, etc.
    direction = None
    type_kw = None
    kws_seen = []
    while i < decl_end_exclusive:
        t = tokens[i]
        if not is_significant(t):
            i += 1
            continue
        if t.kind == TK_IDENT and t.text in DECL_LEAD_KWS:
            if t.text in DIRECTION_KWS:
                direction = t.text
            elif t.text in TYPE_KWS:
                type_kw = t.text
            kws_seen.append(t.text)
            i += 1
        else:
            break

    # Not a declaration-looking thing? Bail.
    if not kws_seen:
        return []

    # Optional packed range: [H:L]
    packed_width_expr = ""
    i = next_sig(tokens, i)
    if i < decl_end_exclusive and tokens[i].kind == TK_PUNCT and tokens[i].text == "[":
        rbr, hi, lo = parse_range_tokens(tokens, i)
        # width = hi - lo + 1 (symbolic). When hi and lo are plain ints, simplify.
        try:
            ihi = int(hi)
            ilo = int(lo)
            packed_width_expr = str(ihi - ilo + 1)
        except ValueError:
            packed_width_expr = f"(({hi}) - ({lo}) + 1)"
        i = next_sig(tokens, rbr + 1)

    # The rest is "name [unpacked]?, name [unpacked]?, ..."
    # Each sub-span separated by comma (at depth 0).
    name_region_spans = split_top_level(tokens, i, decl_end_exclusive, ",")

    is_reg = (type_kw == "reg")  # memories skip flattening

    out: list[UnpackedSym] = []
    for s_lo, s_hi in name_region_spans:
        # Find identifier
        k = next_sig(tokens, s_lo)
        if k >= s_hi or tokens[k].kind != TK_IDENT:
            continue
        name = tokens[k].text
        kk = next_sig(tokens, k + 1)

        # Check for unpacked range after name: `NAME [A:B]`
        dim_first = dim_second = None
        if kk < s_hi and tokens[kk].kind == TK_PUNCT and tokens[kk].text == "[":
            rbr, first, second = parse_range_tokens(tokens, kk)
            # Here `first` is the token text BEFORE the colon, `second` is AFTER.
            if first and second:
                dim_first, dim_second = first, second
            # A single-expression `[X]` is NOT an unpacked range; skip.
            kk = next_sig(tokens, rbr + 1)

        if dim_first is None or dim_second is None:
            continue

        sym = UnpackedSym(
            name=name,
            packed_width_expr=packed_width_expr,
            dim_first=dim_first,
            dim_second=dim_second,
            is_reg=is_reg,
            decl_tokens_start=s_lo,
            decl_tokens_end=s_hi,
        )
        out.append(sym)

    return out


# =============================================================================
# 5. ENUMERATE UNPACKED ARRAYS IN A MODULE
# =============================================================================

def collect_unpacked_symbols(tokens: list[Token], mod: ModuleRange) -> dict[str, UnpackedSym]:
    """
    Collect all unpacked arrays defined within a module (both port list and body).
    `reg` arrays (memories) are skipped for flattening but NOT added to symbol
    table — references are left alone.
    """
    syms: dict[str, UnpackedSym] = {}

    # --- Port list declarations (between '(' and ')') ---
    port_spans = split_top_level(tokens, mod.portlist_lp + 1, mod.portlist_rp, ",")
    for lo, hi in port_spans:
        for s in parse_declaration(tokens, lo, hi, in_port_list=True):
            if s.is_reg:
                continue  # unexpected for port; skip
            syms[s.name] = s

    # --- Body declarations (terminated by ';') ---
    # Walk body, split on top-level ';'
    body_spans = split_top_level(tokens, mod.body_start, mod.body_end, ";")
    for lo, hi in body_spans:
        for s in parse_declaration(tokens, lo, hi, in_port_list=False):
            if s.is_reg:
                # memory: skip entirely (don't add to symbol table -> no rewrite)
                continue
            syms[s.name] = s

    return syms


# =============================================================================
# 6. REWRITER — emits edited token texts
# =============================================================================
#
# We build a mapping from (old_start_idx, old_end_idx_exclusive) -> replacement str.
# Then render by traversing tokens and substituting those ranges.
#
# Two kinds of edits:
#   (a) Declaration edits: rewrite packed/unpacked shape.
#   (b) Reference edits:    rewrite X[i] / X[i][j] / X[i][H:L].

@dataclass
class Edit:
    start: int            # token index, inclusive
    end: int              # token index, exclusive
    replacement: str

    def __repr__(self) -> str:
        return f"Edit({self.start}:{self.end} -> {self.replacement!r})"


def _format_width_times_count(w_expr: str, count_expr: str) -> str:
    """
    Produce a string for the flattened packed width expression:
       flat_width = W * count
    Simplify if both are integer literals.
    """
    try:
        w = int(w_expr) if w_expr else 1
        c = int(count_expr.replace("(", "").replace(")", "").replace(" ", ""))
        return str(w * c)
    except Exception:
        pass
    w_safe = w_expr if w_expr else "1"
    return f"({w_safe}) * {count_expr}"


def rewrite_declaration(tokens: list[Token], sym: UnpackedSym) -> Edit:
    """
    Build an Edit that replaces the declaration's trailing `NAME [lo:hi]`
    portion, converting:
        [W-1:0] NAME [LO:HI]
    into:
        [FLAT_W-1:0] NAME
    where FLAT_W = W * ((HI) - (LO) + 1)  (or W if packed range was implicit).

    Strategy: locate the identifier and the unpacked '[...]' after it,
    compute a replacement, and replace the span starting from the packed
    range (if any) through the unpacked `]`.
    """
    # Find NAME
    # Scan forward from decl_tokens_start, skipping keywords, until we see
    # the one IDENT whose text == sym.name AND is followed by '['
    i = sym.decl_tokens_start
    ident_idx = None
    while i < sym.decl_tokens_end:
        t = tokens[i]
        if t.kind == TK_IDENT and t.text == sym.name:
            # Confirm next sig is '['
            j = next_sig(tokens, i + 1)
            if j < sym.decl_tokens_end and tokens[j].kind == TK_PUNCT and tokens[j].text == "[":
                ident_idx = i
                break
        i += 1
    if ident_idx is None:
        raise RuntimeError(f"could not find '{sym.name}[...]' in its own declaration")

    # Find unpacked '[...]'
    unpk_lb = next_sig(tokens, ident_idx + 1)
    assert tokens[unpk_lb].text == "[", f"expected '[' after name; got {tokens[unpk_lb]}"
    unpk_rb = match_balanced(tokens, unpk_lb, "[", "]")

    # Find packed '[...]' *before* the identifier, if any
    packed_lb = packed_rb = None
    j = prev_sig(tokens, ident_idx)
    # Packed range, if present, ends with ']' then whitespace then identifier
    if j >= 0 and tokens[j].kind == TK_PUNCT and tokens[j].text == "]":
        # find matching '['
        depth = 1
        k = j - 1
        while k >= 0 and depth > 0:
            if tokens[k].kind == TK_PUNCT:
                if tokens[k].text == "]":
                    depth += 1
                elif tokens[k].text == "[":
                    depth -= 1
                    if depth == 0:
                        break
            k -= 1
        if depth == 0:
            packed_lb, packed_rb = k, j

    # Build replacement packed range string
    count_expr = sym.count_expr()

    def is_int(s: str) -> Optional[int]:
        try:
            return int(s)
        except ValueError:
            return None

    if sym.packed_width_expr:
        w_int = is_int(sym.packed_width_expr)
        c_int = is_int(count_expr)
        if w_int is not None and c_int is not None:
            new_packed = f"[{w_int * c_int - 1}:0]"
        elif w_int is not None:
            new_packed = f"[{w_int}*{count_expr}-1:0]"
        else:
            new_packed = f"[({sym.packed_width_expr})*({count_expr})-1:0]"
    else:
        # Originally 1-bit unpacked array (no packed range).
        c_int = is_int(count_expr)
        if c_int is not None:
            new_packed = f"[{c_int - 1}:0]"
        else:
            new_packed = f"[{count_expr}-1:0]"

    # Replacement covers: optional packed range + name + unpacked range.
    # We replace with: new_packed + ' ' + name
    if packed_lb is not None:
        start = packed_lb
    else:
        start = ident_idx
    end_excl = unpk_rb + 1
    replacement = f"{new_packed} {sym.name}"

    return Edit(start=start, end=end_excl, replacement=replacement)


# --- Reference rewriting ---

def rewrite_references(
    tokens: list[Token],
    mod: ModuleRange,
    syms: dict[str, UnpackedSym],
) -> list[Edit]:
    """
    Scan the whole module (header + body) for IDENT '[' sequences where IDENT
    is an unpacked-array name. Rewrite them.

    We skip references that live within the DECLARATION of each symbol
    (those are handled by rewrite_declaration; contaminating them would
    double-edit).
    """
    edits: list[Edit] = []

    # Compute decl spans to skip (exclusive range ['start', 'end')).
    decl_spans: list[tuple[int, int]] = []
    for sym in syms.values():
        decl_spans.append((sym.decl_tokens_start, sym.decl_tokens_end))

    def in_decl(idx: int) -> bool:
        for lo, hi in decl_spans:
            if lo <= idx < hi:
                return True
        return False

    i = mod.mod_start
    while i <= mod.mod_end:
        t = tokens[i]
        if t.kind == TK_IDENT and t.text in syms and not in_decl(i):
            # look ahead for '['
            j = next_sig(tokens, i + 1)
            if j <= mod.mod_end and tokens[j].kind == TK_PUNCT and tokens[j].text == "[":
                # parse the index
                lb = j
                rb = match_balanced(tokens, lb, "[", "]")
                idx_expr = "".join(tk.text for tk in tokens[lb + 1:rb]).strip()

                sym = syms[t.text]
                w = sym.packed_width_expr  # "" means width 1
                if not w:
                    # W=1: packed semantics `X[i]` == unpacked `X[i]` (both single bit).
                    # Skip rewrite. Also skip any inner [j][...] variant (not expected).
                    i = rb + 1
                    continue

                # Check for nested [..][..] after the first close
                k = next_sig(tokens, rb + 1)
                second_lb = second_rb = None
                if k <= mod.mod_end and tokens[k].kind == TK_PUNCT and tokens[k].text == "[":
                    second_lb = k
                    second_rb = match_balanced(tokens, k, "[", "]")
                    inner_expr = "".join(tk.text for tk in tokens[second_lb + 1:second_rb]).strip()
                else:
                    inner_expr = None

                # Compose replacement
                # Base offset: (idx) * W
                try:
                    w_int = int(w)
                    base = f"({idx_expr})*{w_int}"
                except ValueError:
                    base = f"({idx_expr})*({w})"

                if inner_expr is None:
                    # Full-element select: X[(i)*W +: W]
                    try:
                        w_int = int(w)
                        replacement = f"{sym.name}[{base} +: {w_int}]"
                    except ValueError:
                        replacement = f"{sym.name}[{base} +: ({w})]"
                    edits.append(Edit(start=i, end=rb + 1, replacement=replacement))
                    i = rb + 1
                    continue
                else:
                    # Inner could be `H:L` or `bit` (single expr)
                    inner_tokens = tokens[second_lb + 1:second_rb]
                    depth = 0
                    colon_at = None
                    for idx2, tk in enumerate(inner_tokens):
                        if tk.kind == TK_PUNCT:
                            if tk.text in "([{": depth += 1
                            elif tk.text in ")]}": depth -= 1
                            elif tk.text == ":" and depth == 0:
                                colon_at = idx2
                                break

                    def maybe_add(base_s: str, off_s: str) -> str:
                        """Return base [+ off] avoiding '+0' or '+(0)'."""
                        s = off_s.strip()
                        if s == "0" or s == "(0)":
                            return base_s
                        return f"{base_s}+{s}"

                    if colon_at is None:
                        # Single-bit: X[(i)*W + bit]
                        bit_expr = inner_expr
                        try:
                            b_int = int(bit_expr)
                            replacement = f"{sym.name}[{maybe_add(base, str(b_int))}]"
                        except ValueError:
                            replacement = f"{sym.name}[{maybe_add(base, f'({bit_expr})')}]"
                    else:
                        h = "".join(tk.text for tk in inner_tokens[:colon_at]).strip()
                        l = "".join(tk.text for tk in inner_tokens[colon_at + 1:]).strip()
                        # Use +: form with width = h - l + 1
                        try:
                            hi_i = int(h); lo_i = int(l)
                            width = hi_i - lo_i + 1
                            replacement = f"{sym.name}[{maybe_add(base, str(lo_i))} +: {width}]"
                        except ValueError:
                            replacement = (
                                f"{sym.name}[{maybe_add(base, f'({l})')} "
                                f"+: (({h})-({l})+1)]"
                            )
                    edits.append(Edit(start=i, end=second_rb + 1, replacement=replacement))
                    i = second_rb + 1
                    continue
        i += 1

    return edits


# =============================================================================
# 7. APPLY EDITS
# =============================================================================

def apply_edits(tokens: list[Token], edits: list[Edit]) -> str:
    """
    Render the token stream, substituting each edit span with its replacement.
    Edits may overlap declarations we also edited; we handle that by sorting
    and walking.
    """
    if not edits:
        return render(tokens)

    # Sort edits by start. Overlap detection: later edits fully within earlier
    # ones are dropped (they shouldn't happen in our flow).
    edits_sorted = sorted(edits, key=lambda e: (e.start, e.end))
    out_parts: list[str] = []
    i = 0
    for e in edits_sorted:
        if e.start < i:
            # Overlap — skip (should be rare; means redundant edit).
            continue
        # append unedited tokens before the edit
        out_parts.append(render(tokens[i:e.start]))
        out_parts.append(e.replacement)
        i = e.end
    out_parts.append(render(tokens[i:]))
    return "".join(out_parts)


# =============================================================================
# 8. TOP-LEVEL PROCESSOR
# =============================================================================

def process_source(src: str) -> tuple[str, list[str]]:
    """
    Transform source. Returns (new_source, list_of_notes_for_user).
    """
    tokens = tokenize(src)
    mods = find_modules(tokens)
    notes: list[str] = []

    all_edits: list[Edit] = []
    for mod in mods:
        syms = collect_unpacked_symbols(tokens, mod)
        if not syms:
            continue
        for name, sym in syms.items():
            all_edits.append(rewrite_declaration(tokens, sym))
            notes.append(
                f"  module {mod.name}: flatten '{name}' "
                f"(packed={sym.packed_width_expr or '1'} × count={sym.count_expr()})"
            )
        ref_edits = rewrite_references(tokens, mod, syms)
        all_edits.extend(ref_edits)

    return apply_edits(tokens, all_edits), notes


# =============================================================================
# 9. CLI
# =============================================================================

def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(
        prog="unpack2pack",
        description="Flatten unpacked array ports/wires in Verilog/SV source.",
    )
    ap.add_argument("inputs", nargs="+", help="Input .v / .sv files")
    ap.add_argument("-o", "--output", help="Output file (single input only)")
    ap.add_argument(
        "-i", "--inplace",
        action="store_true",
        help="For each input foo.v, write foo_flat.v next to it",
    )
    ap.add_argument("--quiet", action="store_true", help="Suppress per-edit notes")
    args = ap.parse_args(argv)

    if args.output and (args.inplace or len(args.inputs) > 1):
        print("error: -o is only valid for a single input without -i", file=sys.stderr)
        return 2

    for path in args.inputs:
        with open(path, "r") as f:
            src = f.read()
        try:
            new_src, notes = process_source(src)
        except SyntaxError as e:
            print(f"{path}: {e}", file=sys.stderr)
            return 1

        if args.inplace:
            base, ext = os.path.splitext(path)
            out_path = f"{base}_flat{ext}"
            with open(out_path, "w") as f:
                f.write(new_src)
            if not args.quiet:
                print(f"{path} -> {out_path}")
                for line in notes:
                    print(line)
        elif args.output:
            with open(args.output, "w") as f:
                f.write(new_src)
            if not args.quiet:
                print(f"{path} -> {args.output}", file=sys.stderr)
                for line in notes:
                    print(line, file=sys.stderr)
        else:
            sys.stdout.write(new_src)
            if not args.quiet:
                for line in notes:
                    print(line, file=sys.stderr)

    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
