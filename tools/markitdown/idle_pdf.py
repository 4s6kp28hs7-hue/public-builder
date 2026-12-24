"""PDF to Markdown for Idle Pro, on top of Microsoft's MarkItDown.

MarkItDown gives the plain text of a PDF (and the tables it recognizes). Here the layout is read too: titles from the
size of the text and from the bookmarks, paragraphs, lists, bold and italic, code, links, tables with or without lines,
columns, pictures. Headers, footers and page numbers that repeat are left out.

The pages are read a few at a time (Document.read), then render() writes everything: the size of the body text and what
repeats on every page are known only at the end."""

import io
import re
from collections import Counter, defaultdict

import pdfplumber
from pdfminer.pdftypes import resolve1, PDFObjRef

BULLETS = "•‣◦▪▫●○■□◆◇➢➤►▸✓✔·∙\uf0b7\uf0a7\uf0d8\uf076\uf0fc\uf02d\uf06e\uf071\uf0a8\u2023\u2043"
BULLET = re.compile(r"^([%s]|[-–—*](?=\s))\s*" % re.escape(BULLETS))
NUMBER = re.compile(r"^(\(?(?:\d{1,3}|[a-zA-Z]|[ivxIVX]{1,5})[.)])\s+(?=\S)")
MATH = re.compile(r"CMSY|CMEX|MSAM|MSBM|CMMI|esint|stmary|wasy|MathExt|MathSym|Symbol|Cambria ?Math|STIXMath", re.I)
MONO = re.compile(r"cour|mono|consol|menlo|typewriter|cmtt|cmsltt|sltt|lmtt|lucidacons|sourcecode|firacode|inconsol|fixed|jetbrains|letter ?gothic|ocrb", re.I)
BOLD = re.compile(r"bold|black|heavy|semib|demi|cmbx|cmssbx|sfbx|lmroman\d*-bold|-bd|\bbd\b|,b", re.I)
ITALIC = re.compile(r"ital|obliq|cmti|cmsl|cmmi|sfti|-it\b|slant", re.I)
LIGATURES = {"ﬁ": "fi", "ﬂ": "fl", "ﬀ": "ff", "ﬃ": "ffi", "ﬄ": "ffl", "ﬅ": "st", "ﬆ": "st", "\u00ad": "-", "\u00a0": " ",
             "\u200b": "", "\ufeff": "", "\u2028": " "}
ACCENTS = {"`": "\u0300", "´": "\u0301", "\u02ca": "\u0301", "\u02cb": "\u0300", "¨": "\u0308", "ˆ": "\u0302", "˜": "\u0303"}
ACCENTED = re.compile("([%s]) ?([aeiouncAEIOUNCı])" % "".join(re.escape(a) for a in ACCENTS))


def _clean(t):
    for a, b in LIGATURES.items():
        if a in t:
            t = t.replace(a, b)
    t = re.sub(r"\(cid:\d+\)", "", t)
    # signs of private fonts, without a meaning (the ones used as bullets stay)
    return "".join(c for c in t if not ("\ue000" <= c <= "\uf8ff" or c >= "\U000f0000") or c in BULLETS)


def _accents(t):
    """LaTeX without T1 fonts writes "perch´e": the accent is a letter of its own, before (or over) the vowel."""
    import unicodedata

    def one(m):
        base = "i" if m.group(2) == "ı" else m.group(2)
        c = unicodedata.normalize("NFC", base + ACCENTS[m.group(1)])
        return c if len(c) == 1 else m.group(0)

    t = ACCENTED.sub(one, t)
    # "piu`": the accent after the vowel, at the end of a word
    return re.sub(r"(?<=\w)([aeiouAEIOU])([`´])(?=\W|$)", lambda m: unicodedata.normalize("NFC", m.group(1) + ACCENTS[m.group(2)]), t)


class Line:
    """Some words on the same line: one piece of a row (a column of text, a cell of a table without lines)."""
    __slots__ = ("words", "x0", "x1", "top", "bottom", "size", "text", "mono", "bold", "page")

    def __init__(self, words, page):
        self.words = words
        self.page = page
        self.x0 = min(w["x0"] for w in words)
        self.x1 = max(w["x1"] for w in words)
        sizes = Counter()
        mono = bold = n = 0
        for w in words:
            k = len(w["text"])
            sizes[round(w["size"] * 2) / 2] += k
            n += k
            mono += k if w["mono"] else 0
            bold += k if w["bold"] else 0
        self.size = sizes.most_common(1)[0][0]
        big = [w for w in words if w["size"] >= self.size * 0.8] or words
        self.top = min(w["top"] for w in big)
        self.bottom = max(w["bottom"] for w in big)
        self.mono = mono > n * 0.8
        self.bold = bold > n * 0.9
        self.text = " ".join(w["text"] for w in words)

    @property
    def height(self):
        return max(1.0, self.bottom - self.top)


class Block:
    """What a page is made of, from top to bottom: kind = line, table, image, scan, figure (code with text beside it)."""
    __slots__ = ("kind", "top", "bottom", "x0", "x1", "line", "table", "image", "page", "column")

    def __init__(self, kind, page, x0, top, x1, bottom, line=None, table=None, image=None):
        self.kind, self.page = kind, page
        self.x0, self.top, self.x1, self.bottom = x0, top, x1, bottom
        self.line, self.table, self.image = line, table, image
        self.column = 0


class Document:
    def __init__(self, data, images=True):
        self.pdf = pdfplumber.open(io.BytesIO(data))
        self.count = len(self.pdf.pages)
        self.next = 0
        self.pages = []                 # the blocks of each page, in reading order
        self.want_images = images
        self.pictures = {}              # name -> bytes
        self._picture_of = {}           # id of the stream -> name (the same picture on many pages is saved once)
        self._used_on = defaultdict(set)
        self.scans = []                 # pages that are only a picture: their text comes from the OCR of iPadOS
        self.sizes = Counter()
        self.titles = self._bookmarks()

    # ---------------------------------------------------------------- reading

    def read(self, how_many=5):
        """Reads some pages; True when there are others."""
        for i in range(self.next, min(self.count, self.next + how_many)):
            page = self.pdf.pages[i]
            try:
                blocks = self._page(page, i)
            except Exception:
                text = page.extract_text() or ""
                blocks = [self._plain(i, k, t) for k, t in enumerate(text.split("\n")) if t.strip()]
            finally:
                page.close()
            self.pages.append(blocks)
        self.next = min(self.count, self.next + how_many)
        return self.next < self.count

    def _plain(self, page, k, text):
        w = dict(text=text, x0=50, x1=500, top=k * 14.0, bottom=k * 14.0 + 11, size=11, mono=False, bold=False, italic=False, url=None, up=0, base=k * 14.0 + 9)
        l = Line([w], page)
        return Block("line", page, l.x0, l.top, l.x1, l.bottom, line=l)

    def _bookmarks(self):
        out = {}
        try:
            for level, title, *_ in self.pdf.doc.get_outlines():
                t = _key(str(title))
                if t and t not in out:
                    out[t] = level
        except Exception:
            pass
        return out

    def _words(self, page):
        words = page.extract_words(extra_attrs=["fontname", "size"], x_tolerance_ratio=0.17, y_tolerance=2,
                                   keep_blank_chars=False, use_text_flow=False, return_chars=True)
        links = []
        try:
            for h in page.hyperlinks:
                if h.get("uri"):
                    links.append((h["x0"] - 1, h["top"] - 1, h["x1"] + 1, h["bottom"] + 1, str(h["uri"])))
        except Exception:
            pass
        out = []
        flat = sum(1 for w in words if w.get("upright", True))
        for w in words:
            if not w.get("upright", True) and flat > len(words) * 0.5:
                continue                          # text on its side, in the margin
            t = _clean(w["text"])
            if re.fullmatch(r"\(cid:\d+\)", w["text"]):
                t = "\u2022"                      # a sign without a name: a bullet, if it is at the start of a line
            if not t.strip():
                continue
            f = w["fontname"].split("+")[-1]
            math = bool(MATH.search(f))
            if math and t == "\u2022" and ("EX" in f or w["x0"] > page.width * 0.5):
                continue
            c = w["chars"][0]
            base = c["bottom"]
            if c.get("matrix") and w.get("upright", True):
                base = c["bottom"] - (c["matrix"][5] - c["y0"])
                if not c["top"] - w["size"] <= base <= c["bottom"] + w["size"]:
                    base = c["bottom"]
            cx, cy = (w["x0"] + w["x1"]) / 2, (w["top"] + w["bottom"]) / 2
            url = next((u for a, b, c, d, u in links if a <= cx <= c and b <= cy <= d), None)
            mono = bool(MONO.search(f))
            out.append(dict(text=t if mono else _accents(t), x0=w["x0"], x1=w["x1"], top=w["top"], bottom=w["bottom"], size=max(1.0, w["size"]),
                            mono=mono, bold=bool(BOLD.search(f)), italic=bool(ITALIC.search(f)), url=url, up=0, base=base, math=math, unnamed="(cid:" in w["text"] and t == "\u2022"))
        return out

    def _page(self, page, i):
        self.column = 0
        w, h = float(page.width), float(page.height)
        words = self._words(page)
        blocks = []
        pictures = self._images(page, i)
        if sum(len(x["text"]) for x in words) < 12:
            big = [p for p in page.images if (p["x1"] - p["x0"]) * (p["bottom"] - p["top"]) > w * h * 0.35]
            if big or not words and (page.curves or page.rects):
                self.scans.append(i)
                return [Block("scan", i, 0, 0, w, h)]
        # tables drawn with lines
        for box, rows in self._ruled(page, words):
            blocks.append(Block("table", i, *box, table=rows))
            words = [x for x in words if not (box[0] - 1 <= (x["x0"] + x["x1"]) / 2 <= box[2] + 1
                                              and box[1] - 1 <= (x["top"] + x["bottom"]) / 2 <= box[3] + 1)]
        words, figures = _figures(words, i)
        self.column = 0
        return self._layout(words, blocks + pictures + figures, 0, w, i, 0)

    def _layout(self, words, others, lo, hi, i, depth):
        """The blocks of a part of the page in reading order: with two columns, the left one before the right one,
        between one full-width line and the next. A column can have columns (three columns are two cuts)."""
        rows = _rows(words)
        x = _gutter(rows, lo, hi) if depth < 3 else None
        self.column += 1
        me = self.column
        if x is None:
            blocks = list(others)
            rows = [[w for k, w in enumerate(r) if k == 0 or not w.get("unnamed")] for r in rows]
            lines, found = _aligned([[Line(s, i) for s in _segments(r)] for r in rows])
            for box, t in found:
                blocks.append(Block("table", i, *box, table=t))
            for row in lines:
                l = Line([w for s in row for w in s.words], i)
                blocks.append(Block("line", i, l.x0, l.top, l.x1, l.bottom, line=l))
                self.sizes[l.size] += len(l.text)
            for b in blocks:
                b.column = me
            blocks.sort(key=lambda b: (b.top, b.x0))
            return blocks
        wide, rest = [], []
        for r in rows:
            (rest if _splits(r, x) else wide).extend(r)
        across = [b for b in others if b.x0 < x - 8 and b.x1 > x + 8]
        inside = [b for b in others if not (b.x0 < x - 8 and b.x1 > x + 8)]
        full = self._layout(wide, across, lo, hi, i, 9)
        left = self._layout([w for w in rest if (w["x0"] + w["x1"]) / 2 < x], [b for b in inside if (b.x0 + b.x1) / 2 < x], lo, x, i, depth + 1)
        right = self._layout([w for w in rest if (w["x0"] + w["x1"]) / 2 >= x], [b for b in inside if (b.x0 + b.x1) / 2 >= x], x, hi, i, depth + 1)
        out, top = [], -1e9
        for f in full + [None]:
            end = f.top if f else 1e9
            for side in (left, right):
                out += [b for b in side if top <= b.top < end]
            if f:
                out.append(f)
            top = end
        return out

    # ---------------------------------------------------------------- tables with lines

    def _ruled(self, page, words):
        if len(page.lines) + len(page.rects) + len(page.curves) < 3 or len(page.edges) > 6000:
            return []
        out = []
        for t in page.find_tables({"vertical_strategy": "lines", "horizontal_strategy": "lines", "snap_tolerance": 4,
                                   "intersection_tolerance": 5}):
            rows = []
            for r in t.rows:
                rows.append([None if c is None else _cell(words, c) for c in r.cells])
            rows = [r for r in rows if any(c for c in r)]
            # a frame with a table without lines inside: the words are read as they are
            if not rows or any(c is not None and _crowded(words, c) for r in t.rows for c in r.cells):
                continue
            keep = [k for k in range(max(len(r) for r in rows)) if any(k < len(r) and r[k] for r in rows)]
            rows = [[(r[k] or "") if k < len(r) else "" for k in keep] for r in rows]
            cells = [c for r in rows for c in r]
            # a frame around some text, or a drawing: not a table
            if len(keep) < 2 or len(rows) < 2 or sum(1 for c in cells if c) < len(cells) * 0.35:
                continue
            x0, top, x1, bottom = t.bbox
            if any(x0 >= b[0] - 1 and x1 <= b[2] + 1 and top >= b[1] - 1 and bottom <= b[3] + 1 for b, _ in out):
                continue
            out.append(((x0, top, x1, bottom), rows))
        return out

    # ---------------------------------------------------------------- pictures

    def _images(self, page, i):
        if not self.want_images:
            return []
        out = []
        for im in page.images:
            iw, ih = im["x1"] - im["x0"], im["bottom"] - im["top"]
            if iw < 30 or ih < 30:
                continue
            stream = im["stream"]
            key = getattr(stream, "objid", None) or id(stream)
            if key not in self._picture_of:
                self._picture_of[key] = self._save(stream, i)
            name = self._picture_of[key]
            if name:
                self._used_on[name].add(i)
                out.append(Block("image", i, im["x0"], im["top"], im["x1"], im["bottom"], image=name))
        return out

    def _save(self, stream, page):
        from PIL import Image
        try:
            a = {k: resolve1(v) for k, v in stream.attrs.items()}
            w, h = int(a.get("Width", a.get("W", 0))), int(a.get("Height", a.get("H", 0)))
            if w < 24 or h < 24:
                return None
            filters = [str(f[0]) for f in stream.get_filters()]
            name = "image%d" % (len([p for p in self.pictures]) + 1)
            if any("DCT" in f for f in filters):
                data = stream.get_data() if len(filters) > 1 else stream.get_rawdata()
                if not data.startswith(b"\xff\xd8"):
                    return None
                im = Image.open(io.BytesIO(data))
                if im.mode == "CMYK":
                    im = im.convert("RGB")
                    b = io.BytesIO()
                    im.save(b, "JPEG", quality=88)
                    data = b.getvalue()
                name += ".jpg"
            else:
                if any("JPX" in f for f in filters):
                    im = Image.open(io.BytesIO(stream.get_rawdata()))
                else:
                    im = _bitmap(stream, a, w, h)
                if im is None:
                    return None
                lo, hi = im.convert("L").getextrema()
                if lo == hi:                                    # one color: a background
                    return None
                mask = a.get("SMask")
                if mask is not None and im.mode in ("RGB", "L"):
                    try:
                        m = {k: resolve1(v) for k, v in mask.attrs.items()}
                        alpha = _bitmap(mask, m, int(m["Width"]), int(m["Height"]))
                        if alpha is not None:
                            alpha = alpha.convert("L").resize(im.size)
                            if alpha.getextrema()[0] < 250:
                                white = Image.new("RGB", im.size, "white")
                                white.paste(im.convert("RGB"), mask=alpha)
                                im = white
                    except Exception:
                        pass
                b = io.BytesIO()
                im.convert("RGB" if im.mode not in ("L", "P", "1", "RGB") else im.mode).save(b, "PNG")
                data = b.getvalue()
                name += ".png"
            self.pictures[name] = data
            return name
        except Exception:
            return None

    # ---------------------------------------------------------------- writing

    def add_scan(self, page, lines, width, height):
        """The text of a scanned page: lines = [{text, x, y, w, h}] in points, from the OCR."""
        words = []
        for l in lines:
            if not l.get("text", "").strip():
                continue
            size = round(l["h"] * 0.8 * 2) / 2
            x = l["x"]
            step = l["w"] / max(1, len(l["text"]))
            for t in l["text"].split():
                words.append(dict(text=t, x0=x, x1=x + step * len(t), top=l["y"], bottom=l["y"] + l["h"], size=size, mono=False,
                                  bold=False, italic=False, url=None, up=0, base=l["y"] + l["h"] * 0.8))
                x += step * (len(t) + 1)
        self.column = 0
        self.pages[page] = self._layout(words, [], 0, width, page, 0)

    def render(self):
        from idle_layout import render
        return render(self)


def picture_text(lines):
    """The text of a photo or of a screenshot, from the OCR: what is near stays together, a line for each line. A photo of
    a document (long lines) gives None: it is read like a page."""
    ls = [dict(l, text=l["text"].strip()) for l in lines if l.get("text", "").strip()]
    if not ls:
        return ""
    long = sorted(len(l["text"]) for l in ls)
    if long[len(long) // 2] >= 32:
        return None
    # rows with a price or a number on the right (a receipt, a list) are a table: read like a page too
    pairs = numbers = 0
    for a in ls:
        right = [b for b in ls if b is not a and b["x"] > a["x"] + a["w"] and abs((b["y"] + b["h"] / 2) - (a["y"] + a["h"] / 2)) < min(a["h"], b["h"]) * 0.5]
        if right:
            pairs += 1
            numbers += 1 if re.fullmatch(r"[€$£]?\s*-?\d{1,6}(?:[.,:]\d{1,3})*\s*[€$£%]?\s*[A-Z]?", min(right, key=lambda b: b["x"])["text"]) else 0
    if numbers >= 3 and numbers >= pairs * 0.5:
        return None
    group = list(range(len(ls)))

    def root(k):
        while group[k] != k:
            k = group[k]
        return k

    for i, a in enumerate(ls):
        for j, b in enumerate(ls):
            if b["y"] <= a["y"] or i == j:
                continue
            gap = b["y"] - (a["y"] + a["h"])
            over = min(a["x"] + a["w"], b["x"] + b["w"]) - max(a["x"], b["x"])
            small, big = sorted((a["h"], b["h"]))
            if -small * 0.5 < gap < small * 0.9 and over > min(a["w"], b["w"]) * 0.4 and big < small * 1.9:
                group[root(j)] = root(i)
    blocks = defaultdict(list)
    for k, l in enumerate(ls):
        blocks[root(k)].append(l)
    left = [sorted(b, key=lambda l: (l["y"], l["x"])) for b in blocks.values()]
    out = []
    while left:
        first = min(left, key=lambda b: b[0]["y"])
        # side by side: from the left
        row = [b for b in left if b[0]["y"] < first[0]["y"] + first[0]["h"] * 1.2]
        b = min(row, key=lambda b: min(l["x"] for l in b))
        left.remove(b)
        out.append("  \n".join(re.sub(r"^([#>+*-])(?=\s)", r"\\\1", l["text"]) for l in b))
    return "\n\n".join(out)


def _key(t):
    t = re.sub(r"^\s*(?:[\dA-Z]{1,3}\.?)+\s+", "", _accents(_clean(t)))
    return re.sub(r"[\W_]+", "", t).lower()


def _bitmap(stream, a, w, h):
    from PIL import Image
    data = stream.get_data()
    bits = int(a.get("BitsPerComponent", a.get("BPC", 8)) or 8)
    if a.get("ImageMask") is True:
        bits = 1
    cs = a.get("ColorSpace", a.get("CS"))
    palette = None
    n = 1
    if isinstance(cs, list) and cs:
        kind = str(resolve1(cs[0]))
        if "Indexed" in kind or kind.strip("/'") == "I":
            base = resolve1(cs[1])
            comps = _components(base)
            table = resolve1(cs[3])
            table = table.get_data() if hasattr(table, "get_data") else table
            if isinstance(table, str):
                table = table.encode("latin-1")
            palette = (comps, table)
        else:
            n = _components(cs)
    elif cs is not None:
        n = _components(cs)
    if bits == 1 and n == 1 and palette is None:
        row = (w + 7) // 8
        im = Image.frombytes("1", (w, h), data[: row * h].ljust(row * h, b"\0"))
        d = a.get("Decode")
        inverted = isinstance(d, list) and d and float(resolve1(d[0])) == 1
        return im.point(lambda v: 255 - v) if inverted else im
    if bits < 8:
        if n != 1:
            return None
        row = (w * bits + 7) // 8
        out = bytearray()
        top = (1 << bits) - 1
        for y in range(h):
            line = data[y * row:(y + 1) * row]
            px = []
            for b in line:
                for s in range(8 - bits, -1, -bits):
                    px.append((b >> s) & top)
            out += bytes(px[:w]).ljust(w, b"\0")
        data = bytes(out) if palette else bytes(v * 255 // top for v in out)
        bits = 8
    if bits == 16:
        data = data[::2]
    size = w * h * n
    data = data[:size].ljust(size, b"\0")
    if palette:
        comps, table = palette
        im = Image.frombytes("P", (w, h), data)
        rgb = bytearray()
        for k in range(0, len(table) - comps + 1, comps):
            c = table[k:k + comps]
            if comps == 1:
                rgb += bytes([c[0]] * 3)
            elif comps == 4:
                rgb += bytes(int(255 * (1 - c[j] / 255) * (1 - c[3] / 255)) for j in range(3))
            else:
                rgb += c[:3]
        im.putpalette(bytes(rgb[:768]))
        return im
    mode = {1: "L", 3: "RGB", 4: "CMYK"}.get(n)
    if not mode:
        return None
    im = Image.frombytes(mode, (w, h), data)
    return im.convert("RGB") if mode == "CMYK" else im


def _components(cs):
    cs = resolve1(cs)
    if isinstance(cs, list) and cs:
        kind = str(resolve1(cs[0]))
        if "ICCBased" in kind:
            s = resolve1(cs[1])
            return int(resolve1(s.attrs.get("N", 3)))
        if "CalRGB" in kind or "Lab" in kind:
            return 3
        if "DeviceN" in kind:
            return len(resolve1(cs[1]))
        return 1
    t = str(cs)
    return 4 if "CMYK" in t else 3 if "RGB" in t else 1


def _rows(words):
    """The words on the same line, by their baseline (an exponent or an index goes with its line)."""
    rows = []
    for w in sorted(words, key=lambda w: (w.get("math", False), -w["size"], w["top"])):
        best = None
        for r in rows:
            d = abs(r["base"] - w["base"])
            if d < r["size"] * 0.25 or (w["size"] < r["size"] * 0.85 or w.get("math")) and d < r["size"] * 0.62 \
                    and any(-3 <= w["x0"] - o["x1"] < r["size"] or -3 <= o["x0"] - w["x1"] < r["size"] for o in r["words"]):
                if best is None or d < best[0]:
                    best = (d, r)
        if best:
            best[1]["words"].append(w)
        else:
            rows.append(dict(base=w["base"], size=w["size"], words=[w]))
    rows.sort(key=lambda r: r["base"])
    out = []
    for r in rows:
        ws = sorted(r["words"], key=lambda w: w["x0"])
        for a, b in zip(ws, ws[1:]):
            d = r["base"] - b["base"]
            b["up"] = 0
            if b["size"] < r["size"] * 0.8 and len(b["text"]) <= 4 and -2 <= b["x0"] - a["x1"] < 3:
                b["up"] = 1 if d > r["size"] * 0.15 else -1 if d < -r["size"] * 0.08 else 0
        out.append(ws)
    return out


def _figures(words, page):
    """Code (or a drawing made of characters) at the left of a text: read before the text, not mixed with its lines."""
    figures = []
    done = set()
    for start in sorted((w for w in words if w["mono"]), key=lambda w: w["top"]):
        if id(start) in done:
            continue
        # the rows under it that start at the same x
        col = [start]
        for w in sorted(words, key=lambda w: w["top"]):
            if w["mono"] and w["top"] > col[-1]["top"] + w["size"] * 0.5 and abs(w["x0"] - start["x0"]) < 1.5:
                if w["top"] - col[-1]["top"] > w["size"] * 1.9:
                    break
                col.append(w)
        if len(col) < 4:
            continue
        top, bottom, size = col[0]["top"] - 1, col[-1]["bottom"] + 1, start["size"]
        near = sorted((w for w in words if top <= (w["top"] + w["bottom"]) / 2 <= bottom), key=lambda w: w["x0"])
        end, cut = None, None
        for k, w in enumerate(near):
            if end is not None and w["x0"] - end > size * 1.5:
                cut = k
                break
            end = w["x1"] if end is None else max(end, w["x1"])
        if cut is None or not all(w["mono"] for w in near[:cut]) or near[0]["x0"] < start["x0"] - 1.5:
            continue
        beside = near[cut:]
        # a text on the right (and not the comments of the code)
        if sum(1 for w in beside if not w["mono"]) < max(8, len(beside) * 0.5):
            continue
        mine = near[:cut]
        done.update(id(w) for w in mine)
        lines = [Line(r, page) for r in _rows(mine)]
        b = Block("figure", page, start["x0"], min(top, min(w["top"] for w in beside)) - 0.5, end, bottom)
        b.table = lines
        figures.append(b)
    return [w for w in words if id(w) not in done], figures


def _segments(row):
    """A row cut where there is a wide space."""
    out = [[row[0]]]
    for a, b in zip(row, row[1:]):
        gap = b["x0"] - max(w["x1"] for w in out[-1])
        size = max(a["size"], b["size"])
        limit = size * 1.4
        if len(out[-1]) == 1 and len(out) == 1 and (BULLET.match(a["text"] + " ") or NUMBER.match(a["text"] + " x")):
            limit = size * 5                       # "•      text": a bullet far from its text
        if a["mono"] and b["mono"]:
            limit = size * 40                      # the spaces of the code are code
        if gap > limit:
            out.append([b])
        else:
            out[-1].append(b)
    return out


def _splits(row, x):
    """Is there an empty strip at x in this row (or is the row all on one side)?"""
    left = [w["x1"] for w in row if (w["x0"] + w["x1"]) / 2 < x]
    right = [w["x0"] for w in row if (w["x0"] + w["x1"]) / 2 >= x]
    if not left or not right:
        return not any(w["x0"] < x - 4 and w["x1"] > x + 4 for w in row)
    return min(right) - max(left) >= max(5, row[0]["size"] * 0.7) and max(left) <= x + 4 and min(right) >= x - 4


def _gutter(rows, lo, hi):
    """The x of the empty strip between two columns of text (a paper), or None."""
    rows = [r for r in rows if sum(len(w["text"]) for w in r) > 3]
    if len(rows) < 10:
        return None

    def side(ws):
        x0, x1 = min(w["x0"] for w in ws), max(w["x1"] for w in ws)
        top, bottom = min(w["top"] for w in ws), max(w["bottom"] for w in ws)
        # columns of text are full of words, the cells of a table aren't
        full = sum((w["x1"] - w["x0"]) * w["size"] * 1.2 for w in ws) / max(1, (x1 - x0) * (bottom - top))
        return full, x1 - x0, top, bottom

    best = None
    for k in range(50, 151):
        x = lo + (hi - lo) * k / 200
        split = [r for r in rows if _splits(r, x)]
        wide = len(rows) - len(split)
        if wide > len(rows) * 0.45 or (best and wide > best[0][0]):
            continue
        left = [[w for w in r if (w["x0"] + w["x1"]) / 2 < x] for r in split]
        right = [[w for w in r if (w["x0"] + w["x1"]) / 2 >= x] for r in split]
        if sum(1 for r in left if r) < 7 or sum(1 for r in right if r) < 7:
            continue
        a, b = side([w for r in left for w in r]), side([w for r in right for w in r])
        if min(a[0], b[0]) < 0.36 or min(a[1], b[1]) < (hi - lo) * 0.17:
            continue
        # side by side, not one after the other
        if min(a[3], b[3]) - max(a[2], b[2]) < min(a[3] - a[2], b[3] - b[2]) * 0.5:
            continue
        score = (wide, abs(k - 100))
        if best is None or score < best[0]:
            best = (score, x)
    return best[1] if best else None


def _aligned(rows):
    """Tables without lines: some rows in a row, cut in the same columns."""
    out, found, i = [], [], 0
    while i < len(rows):
        j = i
        while j < len(rows) and len(rows[j]) >= 2 and not any(s.mono for s in rows[j]):
            if j > i and rows[j][0].top - rows[j - 1][0].bottom > rows[j][0].height * 2.2:
                break
            j += 1
        t = _table(rows[i:j]) if j - i >= 3 else None
        if t:
            part = [s for r in _recut(rows[i:j]) for s in r]
            head = _header(out[-1], rows[i], part, len(t[0])) if out else None
            if head:
                t.insert(0, head)
                part += out.pop()
            found.append(((min(s.x0 for s in part), min(s.top for s in part), max(s.x1 for s in part), max(s.bottom for s in part)), t))
            i = j
        else:
            out.append(rows[i])
            i += 1
    return out, found


def _header(row, first, part, n):
    """The titles of the columns, when they are too near to look like cells."""
    if first[0].top - row[0].bottom > row[0].height * 1.6:
        return None
    ws = [w for x in row for w in x.words]
    if not n - 1 <= len(ws) <= n * 3:
        return None
    spans = _spans(part)
    if len(spans) != n:
        return None
    cells = [""] * n
    for w in ws:
        c = (w["x0"] + w["x1"]) / 2
        k = min(range(n), key=lambda k: 0 if spans[k][0] <= c <= spans[k][1] else min(abs(c - spans[k][0]), abs(c - spans[k][1])))
        cells[k] = (cells[k] + " " + w["text"]).strip()
    return cells if sum(1 for c in cells if c) >= max(2, n - 1) else None


def _spans(segs):
    spans = []
    for s in sorted(segs, key=lambda s: s.x0):
        if spans and s.x0 < spans[-1][1] - 1:
            spans[-1][1] = max(spans[-1][1], s.x1)
        else:
            spans.append([s.x0, s.x1])
    return spans


def _recut(rows):
    """Columns with little space between them: the words that start at the same x in many rows are cells too."""
    starts = []
    for r in rows:
        for s in r:
            for a, b in zip(s.words, s.words[1:]):
                if b["x0"] - a["x1"] > b["size"] * 0.55:
                    starts.append(b["x0"])
    starts += [s.x0 for r in rows for s in r]
    cuts = [x for x in starts if sum(1 for y in starts if abs(x - y) < 2) >= max(3, len(rows) * 0.4)]
    out = []
    for r in rows:
        n = []
        for s in r:
            part = [s.words[0]]
            for a, b in zip(s.words, s.words[1:]):
                if b["x0"] - a["x1"] > b["size"] * 0.55 and any(abs(b["x0"] - c) < 2 for c in cuts):
                    n.append(Line(part, s.page))
                    part = []
                part.append(b)
            n.append(Line(part, s.page))
        out.append(n)
    return out


def _table(rows):
    rows = _recut(rows)
    segs = [s for r in rows for s in r]
    # columns: the strips covered by the pieces of the rows
    spans = _spans(segs)
    n = len(spans)
    if n < 2 or n > 14:
        return None
    if n == 2 and (len(rows) < 4 and (any(len(r) != 2 for r in rows) or max(len(s.text) for s in segs) > 30) or sum(1 for r in rows if len(r) == 2) < len(rows) * 0.9
                   or BULLET.match(rows[0][0].text) or NUMBER.match(rows[1][0].text)):
        return None
    if sum(len(r) for r in rows) < n * len(rows) * 0.5 or sum(len(s.text) for s in segs) / len(segs) > 45:
        return None
    # a formula or a drawing isn't a table
    if sum(1 for s in segs if re.search(r"[^\W_]{2}|^\W*\d+\W*$", s.text)) < len(segs) * 0.75:
        return None
    if any(sum(1 for r in rows if any(a - 1 <= s.x0 <= b + 1 for s in r)) < len(rows) * 0.3 for a, b in spans):
        return None
    out = []
    for r in rows:
        cells = [""] * n
        for s in r:
            k = next(k for k, (a, b) in enumerate(spans) if a - 1 <= s.x0 <= b + 1)
            cells[k] = (cells[k] + " " + s.text).strip()
        out.append(cells)
    return out


def _cell(words, box):
    x0, top, x1, bottom = box
    inside = [w for w in words if x0 - 1 <= (w["x0"] + w["x1"]) / 2 <= x1 + 1 and top - 1 <= (w["top"] + w["bottom"]) / 2 <= bottom + 1]
    lines = [" ".join(w["text"] for w in r) for r in _rows(inside)]
    text = ""
    for l in lines:
        if text and (BULLET.match(l) or NUMBER.match(l)):
            text += "<br>" + l
        elif text.endswith("-") and l[:1].islower():
            text = text[:-1] + l
        else:
            text = (text + " " + l).strip()
    return text


def _crowded(words, box):
    x0, top, x1, bottom = box
    inside = [w for w in words if x0 - 1 <= (w["x0"] + w["x1"]) / 2 <= x1 + 1 and top - 1 <= (w["top"] + w["bottom"]) / 2 <= bottom + 1]
    if len(inside) < 8:
        return False
    return sum(1 for r in _rows([dict(w) for w in inside]) if len(_segments(r)) > 1) >= 3
