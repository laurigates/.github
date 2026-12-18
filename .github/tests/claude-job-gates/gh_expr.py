"""A small evaluator for the GitHub Actions expression subset the job gates use.

Covers literals ('str', true, false, null, numbers), property paths
(inputs.allowed-bots, github.event.pull_request.user.login), the operators
! && || == != and parentheses, and the functions contains, startsWith,
endsWith and format. It follows the documented semantics the gates rely on:
string comparison and the string functions ignore case, a missing property
is null, == between different types compares them as numbers (null and ''
are both 0), and && / || return an operand, not a boolean.
Reference: https://docs.github.com/en/actions/reference/workflows-and-actions/expressions
"""

import math
import re

_TOKEN = re.compile(
    r"\s*(?:"
    r"(?P<str>'(?:[^']|'')*')"
    r"|(?P<num>-?\d+(?:\.\d+)?)"
    r"|(?P<op>&&|\|\||==|!=|<=|>=|<|>|!|\(|\)|,)"
    r"|(?P<ident>[A-Za-z_][A-Za-z0-9_-]*(?:\.[A-Za-z_*][A-Za-z0-9_-]*|\[[^\]]*\])*)"
    r")"
)


def _tokens(src):
    pos, out = 0, []
    src = src.strip()
    while pos < len(src):
        m = _TOKEN.match(src, pos)
        if not m or m.end() == pos:
            raise ValueError(f"cannot tokenize at {pos}: {src[pos:pos + 30]!r}")
        pos = m.end()
        kind = m.lastgroup
        out.append((kind, m.group(kind)))
    return out


def _num(v):
    if v is None:
        return 0.0
    if isinstance(v, bool):
        return 1.0 if v else 0.0
    if isinstance(v, (int, float)):
        return float(v)
    s = str(v).strip()
    if s == "":
        return 0.0
    try:
        return float(int(s, 0)) if s.lower().startswith("0x") else float(s)
    except ValueError:
        return math.nan


def _str(v):
    if v is None:
        return ""
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, float) and v.is_integer():
        return str(int(v))
    return str(v)


def truthy(v):
    if v is None or v is False:
        return False
    if isinstance(v, (int, float)) and not isinstance(v, bool):
        return v != 0 and not math.isnan(v)
    if isinstance(v, str):
        return v != ""
    return True


def _eq(a, b):
    if isinstance(a, str) and isinstance(b, str):
        return a.casefold() == b.casefold()
    if type(a) is type(b) and not isinstance(a, (str, int, float, bool)) and a is not None:
        return a is b
    return _num(a) == _num(b)


def _format(fmt, *args):
    out, i = [], 0
    while i < len(fmt):
        c = fmt[i]
        if fmt.startswith("{{", i):
            out.append("{")
            i += 2
        elif fmt.startswith("}}", i):
            out.append("}")
            i += 2
        elif c == "{":
            j = fmt.index("}", i)
            out.append(_str(args[int(fmt[i + 1:j])]))
            i = j + 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


_FUNCS = {
    "contains": lambda s, x: (
        any(_eq(e, x) for e in s) if isinstance(s, list) else _str(x).casefold() in _str(s).casefold()
    ),
    "startswith": lambda s, x: _str(s).casefold().startswith(_str(x).casefold()),
    "endswith": lambda s, x: _str(s).casefold().endswith(_str(x).casefold()),
    "format": _format,
}


class _Parser:
    def __init__(self, toks, ctx):
        self.t, self.i, self.ctx = toks, 0, ctx

    def peek(self):
        return self.t[self.i] if self.i < len(self.t) else (None, None)

    def take(self, value=None):
        tok = self.peek()
        if value is not None and tok[1] != value:
            raise ValueError(f"expected {value!r}, got {tok[1]!r}")
        self.i += 1
        return tok

    def parse(self):
        v = self.or_()
        if self.i != len(self.t):
            raise ValueError(f"trailing tokens: {self.t[self.i:]}")
        return v

    def or_(self):
        v = self.and_()
        while self.peek()[1] == "||":
            self.take()
            r = self.and_()
            v = v if truthy(v) else r
        return v

    def and_(self):
        v = self.cmp()
        while self.peek()[1] == "&&":
            self.take()
            r = self.cmp()
            v = r if truthy(v) else v
        return v

    def cmp(self):
        v = self.unary()
        op = self.peek()[1]
        if op in ("==", "!="):
            self.take()
            r = self.unary()
            return _eq(v, r) if op == "==" else not _eq(v, r)
        return v

    def unary(self):
        if self.peek()[1] == "!":
            self.take()
            return not truthy(self.unary())
        return self.primary()

    def primary(self):
        kind, val = self.take()
        if kind == "str":
            return val[1:-1].replace("''", "'")
        if kind == "num":
            return float(val)
        if val == "(":
            v = self.or_()
            self.take(")")
            return v
        if kind == "ident":
            low = val.lower()
            if low == "true":
                return True
            if low == "false":
                return False
            if low == "null":
                return None
            if self.peek()[1] == "(":
                self.take("(")
                args = []
                if self.peek()[1] != ")":
                    args.append(self.or_())
                    while self.peek()[1] == ",":
                        self.take()
                        args.append(self.or_())
                self.take(")")
                fn = _FUNCS.get(low)
                if fn is None:
                    raise ValueError(f"unsupported function {val}")
                return fn(*args)
            return self.lookup(val)
        raise ValueError(f"unexpected token {val!r}")

    def lookup(self, path):
        cur = self.ctx
        for part in path.split("."):
            if isinstance(cur, dict):
                match = [k for k in cur if k.lower() == part.lower()]
                cur = cur[match[0]] if match else None
            else:
                return None
        return cur


def evaluate(expr, ctx):
    """Evaluate an `if:` expression; a ${{ }} wrapper is optional."""
    src = expr.strip()
    if src.startswith("${{") and src.endswith("}}"):
        src = src[3:-2]
    return _Parser(_tokens(src), ctx).parse()
