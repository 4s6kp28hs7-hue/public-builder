"""MarkItDown in Idle Pro: Microsoft's library, with Idle Pro's converters for PDFs, spreadsheets, pictures and audio.

The extension (and the command markitdown of the terminal) drives a Job: begin, some steps (so a long PDF shows its
progress and can be stopped), the text of scanned pages and of audio read by iPadOS, finish."""

import base64
import io
import json
import os
import re
import sys
import warnings

warnings.filterwarnings("ignore")

BASE = "/home/pyodide/ws"
TYPES = ["pdf", "docx", "docm", "pptx", "pptm", "xlsx", "xlsm", "xls", "epub", "msg", "html", "htm", "csv", "json", "xml", "rss", "atom", "ipynb",
         "zip", "png", "jpg", "jpeg", "heic", "webp", "gif", "bmp", "tif", "tiff", "wav", "mp3", "m4a", "aac", "mp4", "mov", "txt"]
IMAGES = ("png", "jpg", "jpeg", "heic", "webp", "gif", "bmp", "tif", "tiff")
AUDIO = ("wav", "mp3", "m4a", "aac", "mp4", "mov")


def _stub_cryptography():
    """pdfminer imports it for encrypted PDFs only: 7 MB that are downloaded when one is found (packages, prepare)."""
    import types
    try:
        import cryptography  # noqa: F401
        return
    except ImportError:
        pass
    names = {"cryptography": {}, "cryptography.hazmat": {}, "cryptography.hazmat.backends": {"default_backend": None},
             "cryptography.hazmat.primitives": {}, "cryptography.hazmat.primitives.ciphers": {"Cipher": None, "algorithms": None, "modes": None}}
    for n, v in names.items():
        m = types.ModuleType(n)
        m.__path__ = []
        m._idle_stub = True
        for k, x in v.items():
            setattr(m, k, x)
        sys.modules[n] = m


_stub_cryptography()


READY = set()                    # the libraries of Pyodide already here (empty again when Python restarts)
HANDED = {}                      # files that weren't in Python's folder, got from the app: path → copy


def packages(path):
    """The libraries of Pyodide a file still needs (downloaded the first time, then kept)."""
    return [p for p in _packages(path) if p not in READY]


def _packages(path):
    e = _ext(path)
    if e == "zip":
        return ["lxml", "Pillow"]
    if e in ("docx", "docm"):
        return ["lxml"]
    if e in ("pptx", "pptm"):
        return ["lxml", "Pillow"]
    if e == "pdf" or e in IMAGES:
        out = ["Pillow"]
        if e == "pdf":
            with open(HANDED.get(path) or _full(path), "rb") as f:
                if b"/Encrypt" in f.read():
                    out.append("cryptography")
        return out
    return []


def prepare(names):
    """After new libraries: MarkItDown looks for them only when it is imported."""
    import importlib
    import importlib.util
    importlib.invalidate_caches()
    if "cryptography" in names:
        for k in [k for k in sys.modules if k == "cryptography" or k.startswith("cryptography.")]:
            if getattr(sys.modules[k], "_idle_stub", False):
                del sys.modules[k]
        importlib.invalidate_caches()
        try:
            from cryptography.hazmat.backends import default_backend
            from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
            import pdfminer.pdfdocument as d
            for n, v in dict(default_backend=default_backend, Cipher=Cipher, algorithms=algorithms, modes=modes).items():
                if hasattr(d, n):
                    setattr(d, n, v)
        except ImportError:
            _stub_cryptography()
            raise ValueError("The first PDF with a protection needs internet, to get a library: then it works offline too.")
    for n in names:
        if importlib.util.find_spec({"Pillow": "PIL"}.get(n, n)) is None:
            raise ValueError("The first conversion of this kind of file needs internet, to get a library: then it works offline too.")
    READY.update(names)
    if "lxml" in names or "Pillow" in names:
        for k in list(sys.modules):
            if k.split(".")[0] in ("markitdown", "mammoth", "pptx", "pdfplumber", "idle_pdf", "idle_layout"):
                del sys.modules[k]


def _full(path):
    return path if os.path.isabs(path) else os.path.join(BASE, path)


def _ext(path):
    return os.path.splitext(path)[1].lower().lstrip(".")


# -------------------------------------------------------------------- Microsoft's library, with our converters first

def markitdown(**options):
    from markitdown import MarkItDown, DocumentConverter, DocumentConverterResult

    class Pdf(DocumentConverter):
        def accepts(self, stream, info, **k):
            return (info.extension or "").lower() == ".pdf" or (info.mimetype or "").startswith("application/pdf")

        def convert(self, stream, info, **k):
            import idle_pdf
            doc = idle_pdf.Document(stream.read(), images=bool(k.get("keep_data_uris")))
            while doc.read(20):
                pass
            text = doc.render()
            for name, data in doc.pictures.items():
                kind = "jpeg" if name.endswith("jpg") else "png"
                text = text.replace("](%s)" % name, "](data:image/%s;base64,%s)" % (kind, base64.b64encode(data).decode()))
            return DocumentConverterResult(markdown=text)

    class Sheet(DocumentConverter):
        def accepts(self, stream, info, **k):
            return (info.extension or "").lower() in (".xlsx", ".xlsm", ".xls")

        def convert(self, stream, info, **k):
            import idle_office
            return DocumentConverterResult(markdown=(idle_office.xls if info.extension.lower() == ".xls" else idle_office.xlsx)(stream))

    class Media(DocumentConverter):
        def accepts(self, stream, info, **k):
            return (info.extension or "").lower().lstrip(".") in IMAGES + AUDIO

        def convert(self, stream, info, **k):
            e = info.extension.lower().lstrip(".")
            return DocumentConverterResult(markdown=(image_info if e in IMAGES else audio_info)(stream.read(), e))

    md = MarkItDown(**options)
    if not options.get("microsoft"):
        for c in (Pdf(), Sheet(), Media()):
            md.register_converter(c, priority=-1.0)
    return md


# -------------------------------------------------------------------- pictures and audio: what the file says of itself

def image_info(data, ext):
    out = []
    try:
        from PIL import Image, ExifTags
        im = Image.open(io.BytesIO(data))
        out.append("ImageSize: %dx%d" % im.size)
        exif = im.getexif()
        tags = {ExifTags.TAGS.get(k, k): v for k, v in exif.items()}
        try:
            tags.update({ExifTags.TAGS.get(k, k): v for k, v in exif.get_ifd(0x8769).items()})
        except Exception:
            pass
        for name, keys in (("Title", ["XPTitle"]), ("Description", ["ImageDescription", "XPComment"]), ("Keywords", ["XPKeywords"]),
                           ("Artist", ["Artist", "XPAuthor"]), ("DateTimeOriginal", ["DateTimeOriginal", "DateTime"]), ("Camera", ["Model"])):
            for k in keys:
                v = tags.get(k)
                if isinstance(v, bytes):
                    v = v.decode("utf-16-le", "ignore")
                v = str(v or "").strip("\0 ").strip()
                if v:
                    out.append("%s: %s" % (name, v))
                    break
        try:
            g = exif.get_ifd(0x8825)
            if 2 in g and 4 in g:
                def deg(v, ref):
                    x = float(v[0]) + float(v[1]) / 60 + float(v[2]) / 3600
                    return -x if ref in ("S", "W") else x
                out.append("GPSPosition: %.5f, %.5f" % (deg(g[2], g.get(1)), deg(g[4], g.get(3))))
        except Exception:
            pass
    except Exception:
        out.append("FileSize: %d bytes" % len(data))
    return "\n".join(out)


def audio_info(data, ext):
    out = []
    if data[:3] == b"ID3" and len(data) > 10:
        size = (data[6] << 21) | (data[7] << 14) | (data[8] << 7) | data[9]
        i, end, v4 = 10, min(len(data), 10 + size), data[3] >= 4
        names = {b"TIT2": "Title", b"TPE1": "Artist", b"TPE2": "Band", b"TALB": "Album", b"TCON": "Genre", b"TRCK": "Track",
                 b"TYER": "CreateDate", b"TDRC": "CreateDate"}
        while i + 10 <= end and data[i:i + 4].strip(b"\0"):
            key = data[i:i + 4]
            b = data[i + 4:i + 8]
            n = ((b[0] << 21) | (b[1] << 14) | (b[2] << 7) | b[3]) if v4 else int.from_bytes(b, "big")
            raw = data[i + 10:i + 10 + n]
            if key in names and raw:
                enc = {0: "latin-1", 1: "utf-16", 2: "utf-16-be", 3: "utf-8"}.get(raw[0], "latin-1")
                t = raw[1:].decode(enc, "ignore").strip("\0 ")
                if t:
                    out.append("%s: %s" % (names[key], t))
            i += 10 + n
    if data[:4] == b"RIFF":
        i = data.find(b"fmt ")
        if i > 0:
            ch, rate, bps = int.from_bytes(data[i + 10:i + 12], "little"), int.from_bytes(data[i + 12:i + 16], "little"), int.from_bytes(data[i + 16:i + 20], "little")
            out += ["NumChannels: %d" % ch, "SampleRate: %d" % rate]
            j = data.find(b"data", i)
            if j > 0 and bps:
                out.append("Duration: %.1f s" % (min(int.from_bytes(data[j + 4:j + 8], "little"), len(data)) / bps))
    return "\n".join(out)


# -------------------------------------------------------------------- a conversion, step by step

class Job:
    def __init__(self, path, options):
        self.path, self.o = path, options
        self.ext = _ext(path)
        self.doc = None
        self.text = None
        self.extra = ""
        self.pictures = {}
        self.scans = []              # pages to read with the OCR of iPadOS (0 = the first)
        self.speech = False
        self.missing = 0
        full = HANDED.pop(path, None) or _full(path)
        if not os.path.exists(full):
            raise FileNotFoundError(path + " isn't on the iPad yet (iCloud is downloading it) or is bigger than 50 MB: try again in a moment.")
        with open(full, "rb") as f:
            self.data = f.read()
        if not self.data:
            raise ValueError("The file is empty.")
        if self.data[:4] == b"\xd0\xcf\x11\xe0" and self.ext in ("docx", "pptx", "xlsx"):
            raise ValueError("The file is protected by a password (or is an old Office file with a new name).")

    def step(self):
        """One piece of the work → {done, note}"""
        if self.ext == "pdf" and self.o.get("pdf") != "microsoft":
            if self.doc is None:
                import idle_pdf
                try:
                    self.doc = idle_pdf.Document(self.data, images=self.o.get("images") == "save")
                except Exception as e:
                    if "assword" in type(e).__name__ + str(e):
                        raise ValueError("The PDF is protected by a password.")
                    raise ValueError("The PDF is damaged, or it isn't a PDF.")
                return dict(done=False, note="%d pages" % self.doc.count)
            more = self.doc.read(4)
            if more:
                return dict(done=False, note="page %d of %d" % (self.doc.next, self.doc.count))
            self.scans = list(self.doc.scans)
            return dict(done=True, note="")
        if self.ext in IMAGES:
            self.text = image_info(self.data, self.ext)
            self.scans = [0]
            return dict(done=True, note="")
        if self.ext in AUDIO:
            self.text = audio_info(self.data, self.ext)
            self.speech = True
            return dict(done=True, note="")
        md = markitdown(microsoft=self.o.get("pdf") == "microsoft" and self.ext == "pdf")
        from markitdown import StreamInfo
        info = StreamInfo(extension="." + self.ext, filename=os.path.basename(self.path), local_path=_full(self.path))
        r = md.convert_stream(io.BytesIO(self.data), stream_info=info, keep_data_uris=self.o.get("images") == "save")
        self.text = r.markdown
        if self.ext in ("json", "xml") and "```" not in self.text:
            self.text = "```%s\n%s\n```" % (self.ext, self.text.strip())
        return dict(done=True, note="")

    def add_ocr(self, page, result):
        lines = result.get("lines") or []
        if not lines:
            self.missing += 1
            return
        if self.doc is not None:
            self.doc.add_scan(page, lines, result.get("width", 600), result.get("height", 800))
        else:
            import idle_pdf
            plain = idle_pdf.picture_text(lines)
            if plain is not None:
                self.extra = plain
                return
            d = idle_pdf.Document.__new__(idle_pdf.Document)
            d.sizes, d.titles, d.pages, d.scans, d.pictures = idle_pdf.Counter(), {}, [[]], [0], {}
            d._used_on, d.count, d.pdf = {}, 1, None
            d.add_scan(0, lines, result.get("width", 600), result.get("height", 800))
            self.extra = d.render().strip()

    def add_speech(self, text):
        if text.strip():
            self.extra = "### Audio Transcript:\n\n" + text.strip()
        else:
            self.missing += 1

    def markdown(self):
        if self.doc is not None:
            text = self.doc.render()
            self.pictures = self.doc.pictures
        else:
            text = (self.text or "").strip()
            if self.extra:
                text = (text + "\n\n" + self.extra).strip()
        return text.strip()

    def finish(self):
        """Writes the Markdown (and its pictures) next to the file → what was done"""
        text = self.markdown()
        if not text:
            raise ValueError("There is no text in this file" + (" (it's only pictures, and no text was recognized in them)." if self.missing else "."))
        folder = self.o.get("folder") or os.path.dirname(self.path)
        stem = os.path.splitext(os.path.basename(self.path))[0]
        out = os.path.join(folder, stem + ".md") if folder else stem + ".md"
        if not self.o.get("overwrite"):
            n = 2
            while os.path.exists(_full(out)):
                out = os.path.join(folder, "%s %d.md" % (stem, n)) if folder else "%s %d.md" % (stem, n)
                n += 1
        name = os.path.splitext(os.path.basename(out))[0] + "_images"
        saved = 0

        def uri(m):
            nonlocal saved
            kind = {"jpeg": "jpg", "svg+xml": "svg", "x-emf": "emf", "x-wmf": "wmf"}.get(m.group(2).lower(), m.group(2).lower())
            try:
                data = base64.b64decode(m.group(3))
            except Exception:
                return "![%s]()" % m.group(1)
            saved += 1
            f = "image%d.%s" % (saved, kind)
            self.pictures[f] = data
            return "![%s](%s)" % (m.group(1), f)

        text = re.sub(r"!\[([^\]]*)\]\(data:image/([\w.+-]+);base64,([A-Za-z0-9+/=\s]+)\)", uri, text)
        used = {f: d for f, d in self.pictures.items() if "](%s)" % f in text}
        if used:
            where = os.path.join(folder, name) if folder else name
            os.makedirs(_full(where), exist_ok=True)
            for f, d in used.items():
                with open(os.path.join(_full(where), f), "wb") as h:
                    h.write(d)
                text = text.replace("](%s)" % f, "](%s/%s)" % (name.replace(" ", "%20").replace("(", "%28").replace(")", "%29"), f))
        if folder:
            os.makedirs(_full(folder), exist_ok=True)
        with open(_full(out), "w", encoding="utf-8") as h:
            h.write(text.rstrip() + "\n")
        return dict(file=out, words=len(re.findall(r"\w+", text)), images=len(used), missing=self.missing)


JOB = None


def call(what, *a):
    """What the extension calls: always JSON, errors included."""
    global JOB
    try:
        if what == "packages":
            return json.dumps(packages(a[0]))
        if what == "prepare":
            prepare(a[0])
            return "{}"
        if what == "begin":
            JOB = Job(a[0], a[1])
            return "{}"
        if what == "step":
            r = JOB.step()
            r.update(scans=JOB.scans if r["done"] else [], speech=JOB.speech)
            return json.dumps(r)
        if what == "ocr":
            JOB.add_ocr(a[0], a[1])
            return "{}"
        if what == "speech":
            JOB.add_speech(a[0])
            return "{}"
        if what == "finish":
            r = JOB.finish()
            JOB = None
            return json.dumps(r)
    except Exception as e:
        JOB = None if what != "packages" else JOB
        m = str(e).strip()
        if type(e).__name__ == "FileConversionException" or not m:
            m = "This file can't be read (" + type(e).__name__ + ")." if not m else m.split("\n")[-1].strip()[:300]
        elif type(e).__name__ == "UnsupportedFormatException":
            m = "This kind of file isn't supported."
        return json.dumps(dict(error=m[:400]))
