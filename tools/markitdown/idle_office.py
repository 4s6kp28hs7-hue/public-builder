"""Spreadsheets to Markdown without pandas: no "NaN", no "Unnamed: 1", clean dates, one table for each block of cells."""

import datetime
import io
import re


def _number(v, fmt):
    fmt = fmt or ""
    if isinstance(v, bool):
        return "TRUE" if v else "FALSE"
    if "%" in fmt and isinstance(v, (int, float)):
        m = re.search(r"0\.(0+)%", fmt)
        return ("%.*f" % (len(m.group(1)) if m else 0, v * 100)) + "%"
    if isinstance(v, float):
        if v == int(v) and abs(v) < 1e15:
            m = re.search(r"0[.,](0+)", fmt)
            return ("%.*f" % (len(m.group(1)), v)) if m else str(int(v))
        m = re.search(r"0\.(0+)", fmt)
        if m and "E" not in fmt:
            return "%.*f" % (len(m.group(1)), v)
        return repr(round(v, 12)).rstrip("0").rstrip(".") if "e" not in repr(v) else repr(v)
    if isinstance(v, datetime.datetime):
        if v.hour == v.minute == v.second == 0:
            return v.date().isoformat()
        return v.strftime("%Y-%m-%d %H:%M" + (":%S" if v.second else ""))
    if isinstance(v, datetime.time):
        return v.strftime("%H:%M" + (":%S" if v.second else ""))
    return str(v)


def _escape(t):
    return re.sub(r"\s*\n\s*", "<br>", t.strip()).replace("|", "\\|")


def _blocks(rows):
    """The parts of a sheet divided by empty rows: a table, or a line of text."""
    out, cur = [], []
    for r in rows + [[]]:
        if any(c for c in r):
            cur.append(r)
        elif cur:
            out.append(cur)
            cur = []
    parts = []
    for b in out:
        # a title written over the table, in one cell
        while len(b) > 1 and sum(1 for c in b[0] if c) == 1 and max(sum(1 for c in r if c) for r in b) > 1:
            parts.append(next(c for c in b[0] if c))
            b = b[1:]
        cols = [k for k in range(max(len(r) for r in b)) if any(k < len(r) and r[k] for r in b)]
        b = [[r[k] if k < len(r) else "" for k in cols] for r in b]
        if len(cols) == 1:
            parts += [r[0] for r in b]
        else:
            line = lambda r: "| " + " | ".join(r) + " |"
            parts.append("\n".join([line(b[0]), "|" + " --- |" * len(cols)] + [line(r) for r in b[1:]]))
    return parts


def xlsx(stream):
    import openpyxl
    data = stream.read()
    book = openpyxl.load_workbook(io.BytesIO(data), data_only=True)
    plain = openpyxl.load_workbook(io.BytesIO(data), data_only=False)
    out = []
    sheets = [s for s in book.worksheets if s.sheet_state == "visible"] or book.worksheets
    for sheet in sheets:
        rows = []
        for row in sheet.iter_rows():
            r = []
            for c in row:
                v = c.value
                if v is None:
                    r.append("")
                    continue
                t = _escape(_number(v, c.number_format))
                link = getattr(c, "hyperlink", None)
                if link is not None and link.target and t:
                    t = "[%s](%s)" % (t, link.target.replace(" ", "%20"))
                r.append(t)
            rows.append(r)
        # formulas never calculated (a file made by a program): the formula itself
        twin = plain[sheet.title]
        for i, row in enumerate(twin.iter_rows()):
            for k, c in enumerate(row):
                if c.data_type == "f" and i < len(rows) and k < len(rows[i]) and not rows[i][k]:
                    f = c.value if isinstance(c.value, str) else getattr(c.value, "text", "")
                    rows[i][k] = _escape(f if f.startswith("=") else "=" + f)
        parts = _blocks(rows)
        out.append("## " + sheet.title + "\n\n" + ("\n\n".join(parts) if parts else "*(empty)*"))
    return "\n\n".join(out)


def xls(stream):
    import xlrd
    book = xlrd.open_workbook(file_contents=stream.read(), formatting_info=False)
    out = []
    for sheet in book.sheets():
        if sheet.visibility:
            continue
        rows = []
        for i in range(sheet.nrows):
            r = []
            for k in range(sheet.ncols):
                c = sheet.cell(i, k)
                if c.ctype == xlrd.XL_CELL_DATE:
                    try:
                        r.append(_number(xlrd.xldate_as_datetime(c.value, book.datemode), ""))
                    except Exception:
                        r.append(str(c.value))
                elif c.ctype == xlrd.XL_CELL_BOOLEAN:
                    r.append("TRUE" if c.value else "FALSE")
                elif c.ctype in (xlrd.XL_CELL_EMPTY, xlrd.XL_CELL_BLANK):
                    r.append("")
                elif c.ctype == xlrd.XL_CELL_ERROR:
                    r.append(xlrd.error_text_from_code.get(c.value, "#ERR"))
                else:
                    r.append(_escape(_number(c.value, "")))
            rows.append(r)
        parts = _blocks(rows)
        out.append("## " + sheet.name + "\n\n" + ("\n\n".join(parts) if parts else "*(empty)*"))
    return "\n\n".join(out)
