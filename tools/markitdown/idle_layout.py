"""From the lines of a PDF (idle_pdf.Document) to Markdown."""

import re
from collections import Counter, defaultdict

from idle_pdf import BULLET, NUMBER, _key

SENTENCE = re.compile(r"[.:;!?…»”\")\]]$")
LEADERS = re.compile(r"^(.{2,}?)\s*(?:[.…·_]\s*){4,}\s*(\d{1,4}|[ivxl]{1,6})$")       # "Chapter 1 ........ 12"
CODE_HINTS = [
    ("python", re.compile(r"^\s*(def \w+\(|import \w+|from \w+ import|print\(|for \w+ in |while .+:$|if .+:$|elif .+:$|class \w+.*:$|with open)", re.M)),
    ("c", re.compile(r"#include\s*<|int main\s*\(|printf\(|std::", re.M)),
    ("java", re.compile(r"public (static|class)|System\.out", re.M)),
    ("sql", re.compile(r"^\s*(SELECT|INSERT INTO|CREATE TABLE|UPDATE)\b", re.M)),
    ("json", re.compile(r"\A\s*[\[{]\s*\"", re.M)),
    ("html", re.compile(r"<(html|div|body|p|a)\b", re.I)),
    ("bash", re.compile(r"^\s*(\$ |sudo |apt |pip install|cd )", re.M)),
]


def render(doc):
    pages = doc.pages
    body = doc.sizes.most_common(1)[0][0] if doc.sizes else 11
    # the most used size, among the ones near it (10.5 and 11 are the same text)
    skip = _repeated(doc)
    levels = _levels(doc, body, skip)
    words = _vocabulary(doc)
    often = {n for n, on in doc._used_on.items() if len(on) >= 4 and len(on) > doc.count * 0.25}     # a logo on every page
    out = Out(words, _spacing(doc, body))
    for blocks in pages:
        blocks = [b for b in blocks if id(b) not in skip and not (b.kind == "image" and b.image in often)]
        margins = _margins(blocks)
        prev = None
        for k, b in enumerate(blocks):
            if b.kind == "table":
                out.table(b.table)
                prev = None
            elif b.kind == "image":
                out.picture(b.image)
            elif b.kind == "figure":
                out.figure(b.table)
                prev = None
            elif b.kind == "scan":
                pass
            else:
                out.line(b, prev, levels.get(id(b)), body, margins.get(b.column, (b.x0, b.x1)))
                prev = b
        out.page_end()
    for n in often:
        doc.pictures.pop(n, None)
    return out.text()


def _vocabulary(doc):
    """The words of the document, to know if a hyphen at the end of a line is only a line break."""
    seen = Counter()
    for p in doc.pages:
        for b in p:
            if b.kind == "line":
                seen.update(re.findall(r"[^\W\d_]+(?:-[^\W\d_]+)*", b.line.text.lower()))
    return seen


def _spacing(doc, body):
    """The usual space between two lines of a paragraph, for lines of the size of the body."""
    gaps = Counter()
    for p in doc.pages:
        lines = [b for b in p if b.kind == "line" and abs(b.line.size - body) < 1]
        for a, b in zip(lines, lines[1:]):
            g = b.top - a.bottom
            if a.column == b.column and -body * 0.6 < g < body * 1.6:
                gaps[round(g * 2) / 2] += 1
    if not gaps:
        return body * 0.25
    # the smallest one among the frequent ones
    most = max(gaps.values())
    return min(g for g, n in gaps.items() if n >= most * 0.4)


def _margins(blocks):
    by = defaultdict(list)
    for b in blocks:
        if b.kind == "line" and len(b.line.text) > 20:
            by[b.column].append(b)
    out = {}
    for c, l in by.items():
        right = sorted(b.x1 for b in l)
        out[c] = (min(b.x0 for b in l), right[int(len(right) * 0.85)])
    return out


def _repeated(doc):
    """Headers, footers and page numbers: the same line in the same place on many pages."""
    skip = set()
    seen = defaultdict(set)
    where = defaultdict(list)
    heights = [max([b.bottom for b in p] or [1]) for p in doc.pages]
    for i, p in enumerate(doc.pages):
        try:
            h = float(doc.pdf.pages[i].height)
        except Exception:
            h = heights[i]
        lines = [b for b in p if b.kind == "line"]
        for b in lines:
            top, bottom = b.top < h * 0.14, b.bottom > h * 0.86
            if not (top or bottom):
                continue
            t = b.line.text.strip()
            if re.fullmatch(r"(?i)(?:pag(?:e|ina|\.)?\s*)?[-–(]?\s*\d{1,4}\s*[-–)]?(?:\s*(?:/|of|di|su)\s*\d{1,4})?", t) and (doc.count > 1 or bottom):
                skip.add(id(b))
                continue
            k = (top, re.sub(r"\d+", "#", t.lower()), round(b.top / 6))
            seen[k].add(i)
            where[k].append(b)
    need = max(3, int(doc.count * 0.3))
    for k, on in seen.items():
        if len(on) >= need or (doc.count == 2 and len(on) == 2):
            skip.update(id(b) for b in where[k])
    return skip


def _levels(doc, body, skip):
    """Which lines are titles, and of which level."""
    found = {}
    sizes = Counter()
    for p in doc.pages:
        lines = [b for b in p if b.kind == "line" and id(b) not in skip]
        for k, b in enumerate(lines):
            l = b.line
            t = l.text.strip()
            if l.mono or len(t) < 2 or LEADERS.match(t) or not re.search(r"[^\W\d_]", t) or BULLET.match(t):
                continue
            before = lines[k - 1] if k else None
            after = lines[k + 1] if k + 1 < len(lines) else None
            near = [x for x in (before, after) if x is not None and x.column == b.column]
            alone_up = before is None or before.column != b.column or b.top - before.bottom > l.height * 0.45 or abs(before.line.size - l.size) > 0.6 \
                or (before.line.bold and not before.line.mono)
            mark = doc.titles.get(_key(t))
            if mark is not None and len(t) < 160 and (l.size >= body * 0.98 or l.bold):
                found[id(b)] = ("m", mark)
                continue
            if l.size >= body * 1.13 and len(t) < 200:
                found[id(b)] = ("s", l.size)
                sizes[l.size] += 1
            elif l.bold and l.size >= body * 0.97 and len(t) < 110 and alone_up and not t.endswith((",", ";")) \
                    and not (after is not None and after.line.bold and len(after.line.text) > 60) \
                    and not re.search(r"\s\d+([.,]\d+)?$", t) and not (NUMBER.match(t) and t.endswith(".") and len(t) > 60):
                found[id(b)] = ("b", l.size)
            elif re.match(r"^(?:[IVX]{1,5}|\d{1,2})\.\s+[A-ZÀ-Þ][A-ZÀ-Þ ,&’'\-]{3,70}$", t) and alone_up:
                found[id(b)] = ("b", l.size)           # "II. RELATED WORK"
    order = sorted(sizes, reverse=True)
    # sizes nearly the same are the same level
    rank, last = {}, None
    n = 0
    for s in order:
        if last is None or last - s > 0.7:
            n += 1
        rank[s] = n
        last = s
    marks = [v for k, v in found.values() if k == "m"]
    shift = 0
    if marks and order:
        # the title of the document is bigger than what is in the bookmarks
        biggest_marked = max((b.line.size for p in doc.pages for b in p if b.kind == "line" and found.get(id(b), ("", 0))[0] == "m"), default=0)
        shift = 1 if order[0] > biggest_marked + 0.7 else 0
    out = {}
    for i, (kind, v) in found.items():
        if kind == "m":
            out[i] = min(6, v + shift)
        elif kind == "s":
            out[i] = min(5, rank[v])
        else:
            out[i] = min(6, (n or 1) + 1)
    if marks:
        # with the bookmarks, the big lines that aren't there are kept only if really big
        for i, (kind, v) in found.items():
            if kind == "s" and v < body * 1.3:
                out[i] = min(6, max(marks) + shift + 1)
    return out


class Out:
    def __init__(self, words=None, spacing=3):
        self.words = words or {}
        self.spacing = spacing
        self.parts = []            # finished blocks
        self.para = []             # the lines of the paragraph being written
        self.kind = None           # text, item, title, code
        self.level = 0
        self.last_level = 0
        self.lists = []            # x of each open list
        self.last_x = 0
        self.mark = ""
        self.code_x = 0
        self.code_w = 5
        self.code_last = None
        self.broken = False        # the paragraph goes on in the next page or column

    # -- end of a block
    def flush(self):
        if not self.para:
            self.kind = None
            return
        if self.kind == "code":
            body = "\n".join(_indents(self.para))
            lang = next((n for n, r in CODE_HINTS if r.search(body)), "")
            fence = "````" if "```" in body else "```"
            self.parts.append(("code", fence + lang + "\n" + body + "\n" + fence))
        else:
            t = self.join(self.para)
            if self.kind == "title":
                t = re.sub(r"\*\*|(?<!\w)\*(?=\S)|(?<=\S)\*(?!\w)", "", t).strip()
                if t:
                    self.parts.append(("title", "#" * self.level + " " + t))
            elif self.kind == "item" and t:
                self.parts.append(("item", "  " * (len(self.lists) - 1) + self.pad() + self.mark + " " + t))
            elif t and self.kind != "item":
                self.parts.append(("text", _start(t)))
        self.para = []
        self.kind = None

    def join(self, lines):
        out = ""
        for t in lines:
            m = re.search(r"([^\W\d_]+)-$", out)
            n = re.match(r"[a-zà-ÿ][^\W\d_]*", t)
            if not out:
                out = t
            elif re.search(r"[^`]`$", out) and re.match(r"`[^`]", t) and out.count("`") % 2 == 0:
                out = out[:-1] + " " + t[1:]               # some code on two lines
            elif m and n:
                a, b = m.group(1).lower(), n.group(0).lower()
                w = self.words
                keep = w.get(a + "-" + b, 0) > 0 or (w.get(a + b, 0) == 0 and w.get(a, 0) > 0 and w.get(b, 0) > 1 and len(a) > 2)
                out = (out if keep else out[:-1]) + t           # "esem- pio", but "chat- optimized"
            else:
                out += ("" if re.search(r"\w[–/]$", out) and t[:1].isdigit() else " ") + t
        out = re.sub(r"\[([^\[\]]+)\]\((\S+?)\) \[([^\[\]]+)\]\(\2\)", r"[\1 \3](\2)", out)     # a link on two lines
        out = re.sub(r"\*\*\s+\*\*", " ", out)
        out = re.sub(r"(?<=\w)\* \*(?=\w)", " ", out)
        return out.strip()

    def pad(self):
        return " " * max(0, len(self.lists) - 1) if self.mark[:1].isdigit() else ""

    def page_end(self):
        # a paragraph can go on in the next page: decided by its first line
        if self.kind in ("text", "item") and self.para and not SENTENCE.search(_plain(self.para[-1])):
            self.broken = True
        elif self.kind != "code":                  # the code can go on too
            self.flush()

    def table(self, rows):
        self.flush()
        self.lists = []
        w = max(len(r) for r in rows)
        rows = [[_escape_cell(c) for c in r] + [""] * (w - len(r)) for r in rows]
        # the same table goes on in the next page
        if self.parts and self.parts[-1][0] == "table" and self.parts[-1][2] == w and self.broken_table:
            head, body = self.parts[-1][1].split("\n", 1)
            if _row(rows[0]) == head:
                rows = rows[1:]
            self.parts[-1] = ("table", self.parts[-1][1] + "".join("\n" + _row(r) for r in rows), w)
            return
        self.parts.append(("table", "\n".join([_row(rows[0]), "|" + " --- |" * w] + [_row(r) for r in rows[1:]]), w))

    @property
    def broken_table(self):
        return True

    def figure(self, lines):
        self.flush()
        before = None
        for l in lines:
            self.code(l, 0 if before is None else l.top - before.bottom, before is None)
            before = l
        self.flush()

    def picture(self, name):
        if self.kind == "text" and self.para and not SENTENCE.search(_plain(self.para[-1])):
            # in the middle of a paragraph: after it
            self.pending = getattr(self, "pending", []) + [name]
            return
        self.flush()
        self.parts.append(("image", "![](%s)" % name))

    # -- one line
    def line(self, b, prev, level, body, margins):
        l = b.line
        text = _style(l, level is not None)
        plain = l.text.strip()
        left, right = margins
        gap = 0 if prev is None else b.top - prev.bottom
        new_place = prev is None or prev.column != b.column or gap < -l.height

        if l.mono and level is None:
            self.code(l, gap, new_place)
            return
        if self.kind == "code":
            self.flush()

        if level is not None:
            level = min(level, self.last_level + 1)
            same = self.kind == "title" and self.level == level and not new_place and gap < l.height * 0.9 and abs(prev.line.size - l.size) < 0.6 \
                and not re.match(r"^\d+(\.\d+)*[.)]?\s", plain)
            if not same:
                self.flush()
                self.kind, self.level, self.lists = "title", level, []
                self.last_level = level
            self.para.append(text)
            return
        if self.kind == "title":
            self.flush()

        toc = LEADERS.match(plain)
        if toc:
            self.flush()
            self.lists = []
            number = re.match(r"(\d+(?:\.\d+)*)\.?\s", toc.group(1))
            depth = number.group(1).count(".") if number else 0
            self.parts.append(("item", "  " * depth + "- " + toc.group(1).strip(" .…·_") + " … " + toc.group(2)))
            return
        m = BULLET.match(plain)
        n = NUMBER.match(plain)
        if n and n.group(1)[0].isalpha() and self.kind != "item" and not re.match(r"[aA(]", n.group(1)):
            n = None                                # "I. Rossi", a name, not a list
        near = prev is not None and not new_place and gap < self.spacing + l.height * 0.35
        full = prev is not None and prev.x1 > right - (right - left) * 0.16
        if n and self.kind == "text" and self.para and near and full and (n.group(1)[0] == "(" or not SENTENCE.search(_plain(self.para[-1]))):
            n = None                                # "(2)" or "3." that starts a line by chance, inside a paragraph
        if m or n:
            self.flush()
            x = l.words[0]["x0"]
            while self.lists and x < self.lists[-1] - 4:
                self.lists.pop()
            if not self.lists or x > self.lists[-1] + 7:
                self.lists.append(x)
            self.kind = "item"
            self.last_x = l.words[1]["x0"] if len(l.words) > 1 else x + l.size
            if m:
                self.mark = "-"
                text = _drop(text, m.end())
            else:
                num = n.group(1).strip("()")
                self.mark = num if num[0].isdigit() and num.endswith(".") else (re.sub(r"\D", "", num) + "." if num[0].isdigit() else "- " + n.group(1))
                text = _drop(text, n.end())
            self.para = [text] if text.strip() else []
            self.broken = False
            if not self.para:
                self.para = [""]
            return

        goes_on = False
        if self.para and self.kind in ("text", "item"):
            before = prev.line if prev is not None else None
            last = _plain(self.para[-1])
            if new_place or self.broken:
                goes_on = bool(last) and not SENTENCE.search(last) and (plain[:1].islower() or last.endswith(("-", ",")) or plain[:1].isdigit() is False and not plain[:1].isupper())
            else:
                close = gap < max(l.height, before.height) * 0.75
                # a bit more space than between the lines of a paragraph, after the end of a sentence
                if SENTENCE.search(last) and gap > self.spacing + l.height * 0.28:
                    close = False
                same_size = abs(before.size - l.size) < 1.1
                if self.kind == "item":
                    goes_on = close and (l.x0 >= self.lists[-1] + 3 or l.x0 > self.lists[-1] - l.size * 2 and not SENTENCE.search(last))
                else:
                    indented = l.x0 > prev.x0 + l.size * 0.9 and SENTENCE.search(last) is not None
                    goes_on = close and same_size and full and not indented
                    if not goes_on and close and same_size and not SENTENCE.search(last) and plain[:1].islower():
                        goes_on = True
                    if goes_on and before.bold != l.bold and SENTENCE.search(last):
                        goes_on = False
        self.broken = False
        if goes_on:
            self.para.append(text)
            return
        short_row = self.kind == "text" and len(self.para) == 1 and prev is not None and not new_place and gap < l.height * 0.6 \
            and prev.x1 < right - (right - left) * 0.16
        self.flush()
        if short_row and self.parts and self.parts[-1][0] == "text":
            # single lines close together (an address, some data): one block, a break after each
            self.parts[-1] = ("text", self.parts[-1][1] + "  \n" + _start(text), )
            self.kind = "row"
            self.para = []
            self.parts.append(("open", ""))
        if self.lists and l.x0 < self.lists[0] + 3:
            self.lists = []
        self.kind = "text"
        self.para = [text]
        if self.parts and self.parts[-1][0] == "open":
            self.parts.pop()
            t = self.parts.pop()[1]
            cut = t.rfind("  \n")
            self.para = [t[:cut] + "  \n" + text]

    def code(self, l, gap, new_place):
        if self.kind != "code":
            self.flush()
            self.kind = "code"
            self.lists = []
            self.code_x = l.x0
            chars = sum(len(w["text"]) for w in l.words)
            self.code_w = max(2.0, sum(w["x1"] - w["x0"] for w in l.words) / max(1, chars))
        elif not new_place and gap > l.height * 0.9:
            self.para += [""] * min(3, int(round(gap / (l.height * 1.15))))
        if l.x0 < self.code_x - 1:
            d = int(round((self.code_x - l.x0) / self.code_w))
            self.para = [" " * d + x if x else x for x in self.para]
            self.code_x = l.x0
        s = ""
        x = self.code_x
        for w in l.words:
            n = int(round((w["x0"] - x) / self.code_w))
            s += " " * (n if not s else max(0 if w["x0"] - x < self.code_w * 0.3 else 1, n)) + w["text"]
            x = w["x1"]
        self.para.append(s)

    def text(self):
        self.flush()
        out = ""
        prev = None
        for p in self.parts:
            if prev:
                out += "\n" if prev == "item" and p[0] == "item" else "\n\n"
            out += p[1]
            prev = p[0]
        for n in getattr(self, "pending", []):
            if "](%s)" % n not in out:
                out += "\n\n![](%s)" % n
        return out.strip() + "\n"


def _indents(lines):
    """The spaces at the start come from positions on the page: 7 or 9 are 8, if the code uses steps of 4 (or 2)."""
    n = [len(x) - len(x.lstrip()) for x in lines if x.strip()]
    inside = [k for k in n if k]
    if len(inside) < 2:
        return lines
    for step in (4, 2):
        if all(min(k % step, step - k % step) <= (1 if step == 4 else 0) for k in inside):
            return [" " * (int(round((len(x) - len(x.lstrip())) / step)) * step) + x.lstrip() if x.strip() else "" for x in lines]
    return lines


def _plain(t):
    return re.sub(r"[*`\\]", "", t).rstrip()


def _drop(text, n):
    """Without the first n characters of the plain text (the bullet), whatever the style marks around them."""
    k = i = 0
    lead = ""
    while i < len(text) and k < n:
        if text[i] in "*`\\" and not (i == 0 and text[0] == "*" and text[1:2] == " "):
            lead += text[i] if text[i] != "\\" else ""
        else:
            k += 1
        i += 1
    rest = text[i:]
    for q in ("***", "**", "*", "`"):
        if lead.startswith(q):
            if rest.lstrip().startswith(q):
                return rest.lstrip()[len(q):].lstrip()
            return q + rest.lstrip()
    return rest.lstrip()


def _start(t):
    # a line that Markdown would read as something else
    return re.sub(r"^(#{1,6} |\+ |> )", r"\\\1", t)


def _escape(t):
    return re.sub(r"([*_`])", r"\\\1", t) if re.search(r"(^|\s)[*_`]\S.*\S[*_`]", t) else re.sub(r"<(?=[a-zA-Z/!])", r"\\<", t)


def _escape_cell(c):
    return re.sub(r"\s+", " ", (c or "").replace("|", "\\|")).strip()


def _row(cells):
    return "| " + " | ".join(cells) + " |"


def _style(l, title):
    """The words of a line with **bold**, *italic*, `code` and links."""
    runs = []
    for k, w in enumerate(l.words):
        up = w["up"]
        space = w["x0"] - l.words[k - 1]["x1"] if k else 0
        gap = k > 0 and space > w["size"] * (0.22 if w["text"][0] in ",.;:!?)" else 0.08)
        s = ("", None) if title else (("`" if w["mono"] else ("**" if w["bold"] else "") + ("*" if w["italic"] else "")), w["url"])
        t = w["text"]
        if up and not w["mono"] and re.fullmatch(r"[\w+\-−*]{1,4}", t):
            t = ("<sup>%s</sup>" if up > 0 else "<sub>%s</sub>") % t
            gap = False
            if runs:
                runs[-1][1] += t
                continue
        elif not w["mono"]:
            t = _escape(t)
        if runs and runs[-1][0] == s:
            runs[-1][1] += (" " if gap else "") + t
        else:
            runs.append([s, t, gap])
    out = ""
    for (m, url), t, gap in runs:
        lead = " " if gap and out else ""
        core = t.strip()
        tail = ""
        if m and m != "`":
            # the punctuation stays out: "**word**," and not "**word,**"
            q = re.match(r"^(.*?)([,;:.]*)$", core, re.S)
            core, tail = (q.group(1).rstrip(), q.group(2)) if q.group(1) else ("", core)
            q = re.match(r"^([,;:.]+\s*)(?=\w)", core)
            if q:
                lead, core = lead + q.group(1), core[q.end():]
        if m and core and re.search(r"\w", core):
            core = m + core + m[::-1]
        if url and core:
            core = "[%s](%s)" % (core, url.replace(" ", "%20").replace(")", "%29"))
        out += lead + core + tail
    return out
