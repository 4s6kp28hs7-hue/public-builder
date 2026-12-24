"""Stand-in for Google's magika (a neural network on onnxruntime, which doesn't run in WebAssembly).
MarkItDown uses it only to guess the type of a file from its bytes: here the signatures of the formats it converts."""
import io
import json
import zipfile
from types import SimpleNamespace as _NS


def _out(label, mime, exts, text):
    o = _NS(label=label, mime_type=mime, extensions=list(exts), is_text=text)
    return _NS(status="ok", prediction=_NS(output=o))


_UNKNOWN = _out("unknown", "application/octet-stream", [], False)
_OOXML = "application/vnd.openxmlformats-officedocument."


def _zip(stream):
    try:
        names = zipfile.ZipFile(stream).namelist()
    except Exception:
        return _out("zip", "application/zip", ["zip"], False)
    if any(n.startswith("word/") for n in names):
        return _out("docx", _OOXML + "wordprocessingml.document", ["docx", "docm"], False)
    if any(n.startswith("ppt/") for n in names):
        return _out("pptx", _OOXML + "presentationml.presentation", ["pptx", "pptm"], False)
    if any(n.startswith("xl/") for n in names):
        return _out("xlsx", _OOXML + "spreadsheetml.sheet", ["xlsx", "xlsm"], False)
    if "META-INF/container.xml" in names:
        return _out("epub", "application/epub+zip", ["epub"], False)
    return _out("zip", "application/zip", ["zip"], False)


def _ole(stream):
    data = stream.read(4_000_000)
    if "__properties_version1.0".encode("utf-16-le") in data:
        return _out("outlook", "application/vnd.ms-outlook", ["msg"], False)
    if "Workbook".encode("utf-16-le") in data or "Book".encode("utf-16-le") in data:
        return _out("xls", "application/vnd.ms-excel", ["xls"], False)
    if "WordDocument".encode("utf-16-le") in data:
        return _out("doc", "application/msword", ["doc"], False)
    if "PowerPoint Document".encode("utf-16-le") in data:
        return _out("ppt", "application/vnd.ms-powerpoint", ["ppt"], False)
    return _UNKNOWN


def _text(head, stream):
    t = head.lstrip(b"\xef\xbb\xbf \t\r\n")
    low = t[:2048].lower()
    if low.startswith((b"<!doctype html", b"<html")) or (b"<html" in low and b"<" == t[:1]):
        return _out("html", "text/html", ["html", "htm", "xhtml", "xht"], True)
    if low.startswith(b"<?xml") or (t[:1] == b"<" and low.startswith((b"<rss", b"<feed"))):
        return _out("xml", "text/xml", ["xml"], True)
    if t[:1] in (b"{", b"["):
        try:
            json.loads(head + stream.read())
            return _out("json", "application/json", ["json"], True)
        except Exception:
            pass
    return _out("txt", "text/plain", ["txt"], True)


class Magika:
    def __init__(self, *a, **k):
        pass

    def identify_bytes(self, content):
        return self.identify_stream(io.BytesIO(content))

    def identify_path(self, path):
        with open(path, "rb") as f:
            return self.identify_stream(f)

    def identify_stream(self, stream):
        start = stream.tell()
        head = stream.read(8192)
        if not head:
            return _out("empty", "inode/x-empty", [], False)
        if head.startswith(b"PK\x03\x04"):
            stream.seek(start)
            return _zip(io.BytesIO(stream.read()))
        if head.startswith(b"\xd0\xcf\x11\xe0\xa1\xb1\x1a\xe1"):
            stream.seek(start)
            return _ole(stream)
        if b"%PDF-" in head[:1024]:
            return _out("pdf", "application/pdf", ["pdf"], False)
        if head.startswith(b"\x89PNG\r\n\x1a\n"):
            return _out("png", "image/png", ["png"], False)
        if head.startswith(b"\xff\xd8\xff"):
            return _out("jpeg", "image/jpeg", ["jpg", "jpeg"], False)
        if head.startswith((b"GIF87a", b"GIF89a")):
            return _out("gif", "image/gif", ["gif"], False)
        if head[:4] == b"RIFF" and head[8:12] == b"WEBP":
            return _out("webp", "image/webp", ["webp"], False)
        if head[:4] == b"RIFF" and head[8:12] == b"WAVE":
            return _out("wav", "audio/x-wav", ["wav"], False)
        if head.startswith(b"ID3") or head[:2] in (b"\xff\xfb", b"\xff\xf3", b"\xff\xf2"):
            return _out("mp3", "audio/mpeg", ["mp3"], False)
        if head[4:8] == b"ftyp":
            if head[8:12] in (b"heic", b"heix", b"mif1", b"msf1"):
                return _out("heif", "image/heif", ["heic", "heif"], False)
            return _out("mp4", "video/mp4", ["mp4", "m4a", "mov"], False)
        if head[:2] in (b"\xff\xfe", b"\xfe\xff"):
            return _out("txt", "text/plain", ["txt"], True)
        if b"\x00" in head:
            return _UNKNOWN
        odd = sum(1 for c in head if c < 9 or 13 < c < 27)
        return _UNKNOWN if odd > len(head) * 0.02 else _text(head, stream)
