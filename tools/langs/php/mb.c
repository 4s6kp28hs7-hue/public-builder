/* The mb_ functions for Idle Pro, written from scratch: the library of ext/mbstring is LGPL, so it isn't used.
   Text is turned into code points (UTF-8, or one byte per character for the 8-bit encodings), worked on, and turned back. */
#include "php.h"
#include "ext/standard/php_string.h"
#include "zend_smart_str.h"
#include <iconv.h>
#include <wctype.h>
#include <wchar.h>

enum { UTF8, BYTES, OTHER };
typedef struct { uint32_t *c; size_t n; } text;
typedef struct { const char *name; const char *aliases; int kind; } encoding;
static const encoding encodings[] = {
	{"BASE64", " base64 ", OTHER}, {"HTML-ENTITIES", " html html-entities ", OTHER}, {"8bit", " 8bit binary ", BYTES},
	{"UTF-8", " utf-8 utf8 ", UTF8}, {"ASCII", " ascii us-ascii 7bit ", BYTES}, {"ISO-8859-1", " iso-8859-1 iso8859-1 latin1 ", BYTES},
	{"ISO-8859-2", " iso-8859-2 latin2 ", OTHER}, {"ISO-8859-5", " iso-8859-5 ", OTHER}, {"ISO-8859-7", " iso-8859-7 ", OTHER},
	{"ISO-8859-9", " iso-8859-9 latin5 ", OTHER}, {"ISO-8859-15", " iso-8859-15 latin-9 ", OTHER}, {"Windows-1251", " windows-1251 cp1251 cp-1251 ", OTHER},
	{"Windows-1252", " windows-1252 cp1252 cp-1252 ", OTHER}, {"KOI8-R", " koi8-r koi8r ", OTHER}, {"UTF-16", " utf-16 utf16 ", OTHER},
	{"UTF-16BE", " utf-16be ucs-2be ucs-2 ", OTHER}, {"UTF-16LE", " utf-16le ucs-2le ", OTHER}, {"UTF-32", " utf-32 utf32 ", OTHER}, {"UTF-32BE", " utf-32be ucs-4be ucs-4 ", OTHER},
	{"UTF-32LE", " utf-32le ucs-4le ", OTHER}, {"EUC-JP", " euc-jp ", OTHER}, {"SJIS", " sjis shift_jis ", OTHER}, {"GB18030", " gb18030 ", OTHER},
	{"BIG-5", " big-5 big5 ", OTHER}, {"EUC-KR", " euc-kr ", OTHER}
};
#define COUNT (sizeof encodings / sizeof *encodings)
static const encoding *internal = &encodings[3];

static const encoding *find(const char *s, size_t l)
{
	char k[40];
	while (l && *s == ' ') { s++; l--; }
	while (l && s[l - 1] == ' ') l--;
	if (l > 36) return NULL;
	k[0] = ' ';
	for (size_t i = 0; i < l; i++) k[i + 1] = tolower((unsigned char)s[i]);
	k[l + 1] = ' '; k[l + 2] = 0;
	for (size_t i = 0; i < COUNT; i++) if (strstr(encodings[i].aliases, k)) return &encodings[i];
	return NULL;
}
static const encoding *arg(zend_string *e, uint32_t n)
{
	if (!e) return internal;
	const encoding *r = find(ZSTR_VAL(e), ZSTR_LEN(e));
	if (!r) zend_argument_value_error(n, "must be a valid encoding, \"%s\" given", ZSTR_VAL(e));
	return r;
}
/* the next code point; -1 = not valid UTF-8 (one byte is skipped) */
static int32_t next(const unsigned char **p, const unsigned char *e)
{
	const unsigned char *s = *p;
	uint32_t c = *s;
	int n = c < 0x80 ? 0 : c >= 0xc2 && c < 0xe0 ? 1 : (c & 0xf0) == 0xe0 ? 2 : c >= 0xf0 && c < 0xf5 ? 3 : -1;
	if (n < 0 || e - s <= n) { (*p)++; return -1; }
	if (n) c &= 0x3f >> n;
	for (int i = 1; i <= n; i++) { if ((s[i] & 0xc0) != 0x80) { *p += i; return -1; } c = c << 6 | (s[i] & 0x3f); }
	*p += n + 1;
	if ((n == 2 && (c < 0x800 || (c >= 0xd800 && c < 0xe000))) || (n == 3 && (c < 0x10000 || c > 0x10ffff))) return -1;
	return c;
}
static text decode(zend_string *s, const encoding *e)
{
	text t = { safe_emalloc(ZSTR_LEN(s) + 1, 4, 0), 0 };
	const unsigned char *p = (const unsigned char *)ZSTR_VAL(s), *end = p + ZSTR_LEN(s);
	if (e->kind == BYTES) while (p < end) t.c[t.n++] = *p++;
	else while (p < end) { int32_t c = next(&p, end); t.c[t.n++] = c < 0 ? '?' : (uint32_t)c; }
	return t;
}
static size_t put(char *o, uint32_t c)
{
	if (c < 0x80) { o[0] = c; return 1; }
	if (c < 0x800) { o[0] = 0xc0 | c >> 6; o[1] = 0x80 | (c & 63); return 2; }
	if (c < 0x10000) { o[0] = 0xe0 | c >> 12; o[1] = 0x80 | (c >> 6 & 63); o[2] = 0x80 | (c & 63); return 3; }
	o[0] = 0xf0 | c >> 18; o[1] = 0x80 | (c >> 12 & 63); o[2] = 0x80 | (c >> 6 & 63); o[3] = 0x80 | (c & 63);
	return 4;
}
static zend_string *encode(const uint32_t *c, size_t n, const encoding *e)
{
	zend_string *r = zend_string_safe_alloc(n, 4, 0, 0);
	size_t l = 0;
	for (size_t i = 0; i < n; i++) if (e->kind == BYTES) ZSTR_VAL(r)[l++] = c[i] < 256 ? c[i] : '?'; else l += put(ZSTR_VAL(r) + l, c[i]);
	ZSTR_VAL(r)[l] = 0;
	return zend_string_truncate(r, l, 0);
}
static zend_long search(text h, text n, zend_long from, bool back)
{
	if (n.n > h.n) return -1;
	zend_long last = h.n - n.n;
	for (zend_long i = back ? last : from; back ? i >= from : i <= last; i += back ? -1 : 1)
		if (!memcmp(h.c + i, n.c, n.n * 4)) return i;
	return -1;
}
static uint32_t lower(uint32_t c) { return c < 128 ? (c >= 'A' && c <= 'Z' ? c + 32 : c) : towlower(c); }
static uint32_t upper(uint32_t c) { return c < 128 ? (c >= 'a' && c <= 'z' ? c - 32 : c) : towupper(c); }
static void fold(text t) { for (size_t i = 0; i < t.n; i++) t.c[i] = lower(t.c[i]); }

enum { UPPER, LOWER, TITLE, FOLD };
static zend_string *change(zend_string *s, int mode, const encoding *e)
{
	text t = decode(s, e);
	uint32_t *o = safe_emalloc(t.n + 1, 8, 0);
	size_t n = 0;
	bool inside = false, simple = mode & 4;
	mode &= 3;
	for (size_t i = 0; i < t.n; i++) {
		uint32_t c = t.c[i];
		if (mode == TITLE) {
			bool letter = iswalpha(c);
			o[n++] = letter ? inside ? lower(c) : upper(c) : c;
			if (letter) inside = true; else if (c != '\'' && c != 0x2019 && !iswdigit(c)) inside = false;
		} else if (c == 0xdf && !simple && (mode == UPPER || mode == FOLD)) { o[n++] = mode == UPPER ? 'S' : 's'; o[n] = o[n - 1]; n++; }
		else o[n++] = mode == UPPER ? upper(c) : lower(c);
	}
	zend_string *r = encode(o, n, e);
	efree(o); efree(t.c);
	return r;
}
static bool valid(zend_string *s, const encoding *e)
{
	const unsigned char *p = (const unsigned char *)ZSTR_VAL(s), *end = p + ZSTR_LEN(s);
	if (e->kind == UTF8) { while (p < end) if (next(&p, end) < 0) return false; }
	else if (!strcmp(e->name, "ASCII")) { while (p < end) if (*p++ > 127) return false; }
	return true;
}
static zend_string *convert(zend_string *s, const encoding *to, const encoding *from)
{
	if (to == from) { if (to->kind != UTF8) return zend_string_copy(s); }
	if ((from->kind == UTF8 || from->kind == BYTES) && (to->kind == UTF8 || to->kind == BYTES)) {
		text t = decode(s, from);
		if (!strcmp(from->name, "ASCII")) for (size_t i = 0; i < t.n; i++) if (t.c[i] > 127) t.c[i] = '?';
		if (!strcmp(to->name, "ASCII")) for (size_t i = 0; i < t.n; i++) if (t.c[i] > 127) t.c[i] = '?';
		zend_string *r = encode(t.c, t.n, to);
		efree(t.c);
		return r;
	}
	if (!strcmp(to->name, "BASE64")) { zval f, a[1], v; ZVAL_STRING(&f, "base64_encode"); ZVAL_STR(&a[0], s); call_user_function(NULL, NULL, &f, &v, 1, a); zval_ptr_dtor(&f); return Z_STR(v); }
	if (!strcmp(from->name, "BASE64")) { zval f, a[1], v; ZVAL_STRING(&f, "base64_decode"); ZVAL_STR(&a[0], s); call_user_function(NULL, NULL, &f, &v, 1, a); zval_ptr_dtor(&f); return Z_TYPE(v) == IS_STRING ? Z_STR(v) : ZSTR_EMPTY_ALLOC(); }
	if (!strcmp(to->name, "HTML-ENTITIES")) {
		text t = decode(s, from);
		smart_str o = {0};
		for (size_t i = 0; i < t.n; i++) if (t.c[i] < 128) smart_str_appendc(&o, t.c[i]); else { smart_str_appends(&o, "&#"); smart_str_append_unsigned(&o, t.c[i]); smart_str_appendc(&o, ';'); }
		efree(t.c);
		smart_str_0(&o);
		return o.s ? o.s : ZSTR_EMPTY_ALLOC();
	}
	/* mbstring writes UTF-16 and UTF-32 big endian, without a mark */
	const char *t = !strcmp(to->name, "UTF-16") ? "UTF-16BE" : !strcmp(to->name, "UTF-32") ? "UTF-32BE" : to->name;
	iconv_t d = iconv_open(t, from->kind == BYTES ? "ISO-8859-1" : from->name);
	if (d == (iconv_t)-1) return NULL;
	zend_string *r = zend_string_safe_alloc(ZSTR_LEN(s), 4, 16, 0);
	char *i = ZSTR_VAL(s), *o = ZSTR_VAL(r);
	size_t il = ZSTR_LEN(s), ol = ZSTR_LEN(r);
	while (il) {
		if (iconv(d, &i, &il, &o, &ol) != (size_t)-1) break;
		if (ol < 8) break;
		char q[] = "?", *qp = q; size_t ql = 1;               /* what can't be converted becomes a question mark */
		iconv_t k = iconv_open(t, "UTF-8");
		iconv(k, &qp, &ql, &o, &ol);
		iconv_close(k);
		i++; il--;
	}
	iconv_close(d);
	*o = 0;
	return zend_string_truncate(r, o - ZSTR_VAL(r), 0);
}

#define ENC(n) const encoding *e = arg(en, n); if (!e) RETURN_THROWS()

PHP_FUNCTION(mb_language)
{
	zend_string *l = NULL;
	ZEND_PARSE_PARAMETERS_START(0, 1) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(l) ZEND_PARSE_PARAMETERS_END();
	if (l) RETURN_TRUE;
	RETURN_STRING("neutral");
}
PHP_FUNCTION(mb_internal_encoding)
{
	zend_string *en = NULL;
	ZEND_PARSE_PARAMETERS_START(0, 1) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	if (!en) RETURN_STRING(internal->name);
	ENC(1);
	internal = e;
	RETURN_TRUE;
}
PHP_FUNCTION(mb_substitute_character)
{
	zval *v = NULL;
	ZEND_PARSE_PARAMETERS_START(0, 1) Z_PARAM_OPTIONAL Z_PARAM_ZVAL_OR_NULL(v) ZEND_PARSE_PARAMETERS_END();
	if (v) RETURN_TRUE;
	RETURN_LONG('?');
}
PHP_FUNCTION(mb_detect_order)
{
	zval *v = NULL;
	ZEND_PARSE_PARAMETERS_START(0, 1) Z_PARAM_OPTIONAL Z_PARAM_ZVAL_OR_NULL(v) ZEND_PARSE_PARAMETERS_END();
	if (v) RETURN_TRUE;
	array_init(return_value);
	add_next_index_string(return_value, "ASCII");
	add_next_index_string(return_value, "UTF-8");
}
PHP_FUNCTION(mb_list_encodings)
{
	ZEND_PARSE_PARAMETERS_NONE();
	array_init(return_value);
	for (size_t i = 0; i < COUNT; i++) add_next_index_string(return_value, encodings[i].name);
}
PHP_FUNCTION(mb_str_split)
{
	zend_string *s, *en = NULL;
	zend_long k = 1;
	ZEND_PARSE_PARAMETERS_START(1, 3) Z_PARAM_STR(s) Z_PARAM_OPTIONAL Z_PARAM_LONG(k) Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	if (k <= 0) { zend_argument_value_error(2, "must be greater than 0"); RETURN_THROWS(); }
	ENC(3);
	text t = decode(s, e);
	array_init(return_value);
	for (size_t i = 0; i < t.n; i += k) add_next_index_str(return_value, encode(t.c + i, MIN((size_t)k, t.n - i), e));
	efree(t.c);
}
PHP_FUNCTION(mb_strlen)
{
	zend_string *s, *en = NULL;
	ZEND_PARSE_PARAMETERS_START(1, 2) Z_PARAM_STR(s) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(2);
	if (e->kind == BYTES) RETURN_LONG(ZSTR_LEN(s));
	const unsigned char *p = (const unsigned char *)ZSTR_VAL(s), *end = p + ZSTR_LEN(s);
	zend_long n = 0;
	while (p < end) { next(&p, end); n++; }
	RETURN_LONG(n);
}
static void position(INTERNAL_FUNCTION_PARAMETERS, bool back, bool nocase)
{
	zend_string *h, *n, *en = NULL;
	zend_long from = 0;
	ZEND_PARSE_PARAMETERS_START(2, 4) Z_PARAM_STR(h) Z_PARAM_STR(n) Z_PARAM_OPTIONAL Z_PARAM_LONG(from) Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(4);
	text a = decode(h, e), b = decode(n, e);
	if (nocase) { fold(a); fold(b); }
	zend_long r;
	if (from > (zend_long)a.n || from < -(zend_long)a.n) {
		efree(a.c); efree(b.c);
		zend_argument_value_error(3, "must be contained in argument #1 ($haystack)");
		RETURN_THROWS();
	}
	if (!back) r = search(a, b, from < 0 ? from + (zend_long)a.n : from, false);
	else if (from >= 0) r = search(a, b, from, true);
	else { text c = { a.c, MIN(a.n, a.n + from + b.n) }; r = search(c, b, 0, true); }
	efree(a.c); efree(b.c);
	if (r < 0) RETURN_FALSE;
	RETURN_LONG(r);
}
PHP_FUNCTION(mb_strpos) { position(INTERNAL_FUNCTION_PARAM_PASSTHRU, false, false); }
PHP_FUNCTION(mb_strrpos) { position(INTERNAL_FUNCTION_PARAM_PASSTHRU, true, false); }
PHP_FUNCTION(mb_stripos) { position(INTERNAL_FUNCTION_PARAM_PASSTHRU, false, true); }
PHP_FUNCTION(mb_strripos) { position(INTERNAL_FUNCTION_PARAM_PASSTHRU, true, true); }
static void part(INTERNAL_FUNCTION_PARAMETERS, bool back, bool nocase)
{
	zend_string *h, *n, *en = NULL;
	bool before = false;
	ZEND_PARSE_PARAMETERS_START(2, 4) Z_PARAM_STR(h) Z_PARAM_STR(n) Z_PARAM_OPTIONAL Z_PARAM_BOOL(before) Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(4);
	text a = decode(h, e), k = decode(h, e), b = decode(n, e);
	if (nocase) { fold(k); fold(b); }
	zend_long r = search(k, b, 0, back);
	if (r >= 0) RETVAL_STR(before ? encode(a.c, r, e) : encode(a.c + r, a.n - r, e)); else RETVAL_FALSE;
	efree(a.c); efree(b.c); efree(k.c);
}
PHP_FUNCTION(mb_strstr) { part(INTERNAL_FUNCTION_PARAM_PASSTHRU, false, false); }
PHP_FUNCTION(mb_stristr) { part(INTERNAL_FUNCTION_PARAM_PASSTHRU, false, true); }
PHP_FUNCTION(mb_strrchr) { part(INTERNAL_FUNCTION_PARAM_PASSTHRU, true, false); }
PHP_FUNCTION(mb_substr_count)
{
	zend_string *h, *n, *en = NULL;
	ZEND_PARSE_PARAMETERS_START(2, 3) Z_PARAM_STR(h) Z_PARAM_STR(n) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(3);
	if (!ZSTR_LEN(n)) { zend_argument_must_not_be_empty_error(2); RETURN_THROWS(); }
	text a = decode(h, e), b = decode(n, e);
	zend_long r = 0, at = 0;
	while ((at = search(a, b, at, false)) >= 0) { r++; at += b.n; }
	efree(a.c); efree(b.c);
	RETURN_LONG(r);
}
static void range(size_t n, zend_long *from, zend_long *len, bool none)
{
	zend_long l = n;
	if (*from < 0) *from = MAX(0, l + *from);
	if (*from > l) *from = l;
	if (none) *len = l - *from; else if (*len < 0) *len = MAX(0, l - *from + *len);
	if (*len > l - *from) *len = l - *from;
}
PHP_FUNCTION(mb_substr)
{
	zend_string *s, *en = NULL;
	zend_long from, len = 0;
	bool none = true;
	ZEND_PARSE_PARAMETERS_START(2, 4) Z_PARAM_STR(s) Z_PARAM_LONG(from) Z_PARAM_OPTIONAL Z_PARAM_LONG_OR_NULL(len, none) Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	if (ZEND_NUM_ARGS() < 3) none = true;
	ENC(4);
	text t = decode(s, e);
	range(t.n, &from, &len, none);
	RETVAL_STR(encode(t.c + from, len, e));
	efree(t.c);
}
PHP_FUNCTION(mb_strcut)
{
	zend_string *s, *en = NULL;
	zend_long from, len = 0;
	bool none = true;
	ZEND_PARSE_PARAMETERS_START(2, 4) Z_PARAM_STR(s) Z_PARAM_LONG(from) Z_PARAM_OPTIONAL Z_PARAM_LONG_OR_NULL(len, none) Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	if (ZEND_NUM_ARGS() < 3) none = true;
	ENC(4);
	range(ZSTR_LEN(s), &from, &len, none);
	if (e->kind != BYTES) {
		zend_long end = from + len;
		while (from > 0 && (ZSTR_VAL(s)[from] & 0xc0) == 0x80) from--;
		while (end > from && end < (zend_long)ZSTR_LEN(s) && (ZSTR_VAL(s)[end] & 0xc0) == 0x80) end--;
		len = end - from;
	}
	RETURN_STRINGL(ZSTR_VAL(s) + from, len);
}
static int width(uint32_t c)
{
	return (c >= 0x1100 && c <= 0x115f) || (c >= 0x11a3 && c <= 0x11a7) || (c >= 0x2e80 && c <= 0x303e) || (c >= 0x3041 && c <= 0xa4cf) || (c >= 0xac00 && c <= 0xd7a3)
		|| (c >= 0xf900 && c <= 0xfaff) || (c >= 0xfe30 && c <= 0xfe6f) || (c >= 0xff00 && c <= 0xff60) || (c >= 0xffe0 && c <= 0xffe6)
		|| (c >= 0x1f300 && c <= 0x1f64f) || (c >= 0x1f900 && c <= 0x1f9ff) || (c >= 0x20000 && c <= 0x3fffd) ? 2 : 1;
}
PHP_FUNCTION(mb_strwidth)
{
	zend_string *s, *en = NULL;
	ZEND_PARSE_PARAMETERS_START(1, 2) Z_PARAM_STR(s) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(2);
	text t = decode(s, e);
	zend_long w = 0;
	for (size_t i = 0; i < t.n; i++) w += width(t.c[i]);
	efree(t.c);
	RETURN_LONG(w);
}
PHP_FUNCTION(mb_strimwidth)
{
	zend_string *s, *m = NULL, *en = NULL;
	zend_long from, w;
	ZEND_PARSE_PARAMETERS_START(3, 5) Z_PARAM_STR(s) Z_PARAM_LONG(from) Z_PARAM_LONG(w) Z_PARAM_OPTIONAL Z_PARAM_STR(m) Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(5);
	if (!m) m = ZSTR_EMPTY_ALLOC();
	text t = decode(s, e), k = decode(m, e);
	zend_long len = 0, all = 0, mark = 0;
	range(t.n, &from, &len, true);
	for (zend_long i = from; i < (zend_long)t.n; i++) all += width(t.c[i]);
	for (size_t i = 0; i < k.n; i++) mark += width(k.c[i]);
	if (w < 0) w = MAX(0, all + w);
	if (all <= w) RETVAL_STR(encode(t.c + from, len, e));
	else {
		zend_long room = MAX(0, w - mark), n = 0, used = 0;
		while (from + n < (zend_long)t.n && used + width(t.c[from + n]) <= room) used += width(t.c[from + n++]);
		zend_string *a = encode(t.c + from, n, e);
		RETVAL_STR(zend_string_concat2(ZSTR_VAL(a), ZSTR_LEN(a), ZSTR_VAL(m), ZSTR_LEN(m)));
		zend_string_release(a);
	}
	efree(t.c); efree(k.c);
}
/* "auto", "UTF-8, ISO-8859-1" or an array: the first encoding in which the text is valid */
static const encoding *guess(zend_string *s, zend_string *l, HashTable *a, uint32_t n, bool *bad)
{
	const encoding *found = NULL;
	*bad = false;
	if (a) {
		zval *v;
		ZEND_HASH_FOREACH_VAL(a, v) {
			zend_string *t = zval_get_string(v);
			const encoding *e = find(ZSTR_VAL(t), ZSTR_LEN(t));
			if (!e) { *bad = true; zend_argument_value_error(n, "contains invalid encoding \"%s\"", ZSTR_VAL(t)); }
			else if (!found && valid(s, e)) found = e;
			zend_string_release(t);
			if (*bad) return NULL;
		} ZEND_HASH_FOREACH_END();
		return found;
	}
	if (!l || zend_string_equals_literal_ci(l, "auto")) return valid(s, &encodings[4]) ? &encodings[4] : valid(s, &encodings[3]) ? &encodings[3] : NULL;
	const char *p = ZSTR_VAL(l), *end = p + ZSTR_LEN(l);
	while (p <= end) {
		const char *c = memchr(p, ',', end - p);
		if (!c) c = end;
		const encoding *e = find(p, c - p);
		if (!e) {
			if (c - p == 4 && !strncasecmp(p, "auto", 4)) e = valid(s, &encodings[3]) ? &encodings[3] : &encodings[5];
			else { *bad = true; zend_argument_value_error(n, "contains invalid encoding \"%.*s\"", (int)(c - p), p); return NULL; }
		}
		if (!found && valid(s, e)) found = e;
		p = c + 1;
	}
	return found;
}
PHP_FUNCTION(mb_detect_encoding)
{
	zend_string *s, *l = NULL;
	HashTable *a = NULL;
	bool strict = false, bad;
	ZEND_PARSE_PARAMETERS_START(1, 3) Z_PARAM_STR(s) Z_PARAM_OPTIONAL Z_PARAM_ARRAY_HT_OR_STR_OR_NULL(a, l) Z_PARAM_BOOL(strict) ZEND_PARSE_PARAMETERS_END();
	const encoding *e = guess(s, l, a, 2, &bad);
	if (bad) RETURN_THROWS();
	if (!e) RETURN_FALSE;
	RETURN_STRING(e->name);
}
static void convert_all(zval *out, HashTable *in, const encoding *to, zend_string *l, HashTable *a, bool *bad)
{
	zend_ulong i; zend_string *k; zval *v;
	array_init(out);
	ZEND_HASH_FOREACH_KEY_VAL(in, i, k, v) {
		zval n;
		ZVAL_DEREF(v);
		if (Z_TYPE_P(v) == IS_STRING) {
			const encoding *f = (l || a) ? guess(Z_STR_P(v), l, a, 3, bad) : internal;
			if (*bad) return;
			zend_string *r = convert(Z_STR_P(v), to, f ? f : internal);
			ZVAL_STR(&n, r ? r : ZSTR_EMPTY_ALLOC());
		} else if (Z_TYPE_P(v) == IS_ARRAY) { convert_all(&n, Z_ARRVAL_P(v), to, l, a, bad); if (*bad) return; }
		else ZVAL_COPY(&n, v);
		if (k) zend_hash_update(Z_ARRVAL_P(out), k, &n); else zend_hash_index_update(Z_ARRVAL_P(out), i, &n);
	} ZEND_HASH_FOREACH_END();
}
PHP_FUNCTION(mb_convert_encoding)
{
	zend_string *s, *t, *l = NULL;
	HashTable *sa = NULL, *a = NULL;
	bool bad = false;
	ZEND_PARSE_PARAMETERS_START(2, 3) Z_PARAM_ARRAY_HT_OR_STR(sa, s) Z_PARAM_STR(t) Z_PARAM_OPTIONAL Z_PARAM_ARRAY_HT_OR_STR_OR_NULL(a, l) ZEND_PARSE_PARAMETERS_END();
	const encoding *to = arg(t, 2);
	if (!to) RETURN_THROWS();
	if (sa) { convert_all(return_value, sa, to, l, a, &bad); if (bad) RETURN_THROWS(); return; }
	const encoding *f = (l || a) ? guess(s, l, a, 3, &bad) : internal;
	if (bad) RETURN_THROWS();
	if (!f) { php_error_docref(NULL, E_WARNING, "Unable to detect character encoding"); RETURN_FALSE; }
	zend_string *r = convert(s, to, f);
	if (!r) RETURN_FALSE;
	RETURN_STR(r);
}
PHP_FUNCTION(mb_convert_case)
{
	zend_string *s, *en = NULL;
	zend_long m;
	ZEND_PARSE_PARAMETERS_START(2, 3) Z_PARAM_STR(s) Z_PARAM_LONG(m) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(3);
	if (m < 0 || m > 7) { zend_argument_value_error(2, "must be one of the MB_CASE_* constants"); RETURN_THROWS(); }
	RETURN_STR(change(s, m, e));
}
static void cased(INTERNAL_FUNCTION_PARAMETERS, int m)
{
	zend_string *s, *en = NULL;
	ZEND_PARSE_PARAMETERS_START(1, 2) Z_PARAM_STR(s) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(2);
	RETURN_STR(change(s, m, e));
}
PHP_FUNCTION(mb_strtoupper) { cased(INTERNAL_FUNCTION_PARAM_PASSTHRU, UPPER); }
PHP_FUNCTION(mb_strtolower) { cased(INTERNAL_FUNCTION_PARAM_PASSTHRU, LOWER); }
static void first(INTERNAL_FUNCTION_PARAMETERS, bool up)
{
	zend_string *s, *en = NULL;
	ZEND_PARSE_PARAMETERS_START(1, 2) Z_PARAM_STR(s) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(2);
	text t = decode(s, e);
	if (t.n) t.c[0] = up ? upper(t.c[0]) : lower(t.c[0]);
	RETVAL_STR(encode(t.c, t.n, e));
	efree(t.c);
}
PHP_FUNCTION(mb_ucfirst) { first(INTERNAL_FUNCTION_PARAM_PASSTHRU, true); }
PHP_FUNCTION(mb_lcfirst) { first(INTERNAL_FUNCTION_PARAM_PASSTHRU, false); }
static bool blank(uint32_t c, text *k)
{
	if (k) { for (size_t i = 0; i < k->n; i++) if (k->c[i] == c) return true; return false; }
	return c == ' ' || (c >= 9 && c <= 13) || c == 0 || c == 0x85 || c == 0xa0 || c == 0x1680 || c == 0x180e || (c >= 0x2000 && c <= 0x200a)
		|| c == 0x2028 || c == 0x2029 || c == 0x202f || c == 0x205f || c == 0x3000;
}
static void trim(INTERNAL_FUNCTION_PARAMETERS, int side)
{
	zend_string *s, *c = NULL, *en = NULL;
	ZEND_PARSE_PARAMETERS_START(1, 3) Z_PARAM_STR(s) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(c) Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(3);
	text t = decode(s, e), k = {0};
	if (c) k = decode(c, e);
	size_t a = 0, b = t.n;
	if (side & 1) while (a < b && blank(t.c[a], c ? &k : NULL)) a++;
	if (side & 2) while (b > a && blank(t.c[b - 1], c ? &k : NULL)) b--;
	RETVAL_STR(encode(t.c + a, b - a, e));
	efree(t.c);
	if (c) efree(k.c);
}
PHP_FUNCTION(mb_trim) { trim(INTERNAL_FUNCTION_PARAM_PASSTHRU, 3); }
PHP_FUNCTION(mb_ltrim) { trim(INTERNAL_FUNCTION_PARAM_PASSTHRU, 1); }
PHP_FUNCTION(mb_rtrim) { trim(INTERNAL_FUNCTION_PARAM_PASSTHRU, 2); }
static bool all_valid(HashTable *h, const encoding *e)
{
	zend_string *k; zval *v;
	ZEND_HASH_FOREACH_STR_KEY_VAL(h, k, v) {
		ZVAL_DEREF(v);
		if ((k && !valid(k, e)) || (Z_TYPE_P(v) == IS_STRING && !valid(Z_STR_P(v), e)) || (Z_TYPE_P(v) == IS_ARRAY && !all_valid(Z_ARRVAL_P(v), e))) return false;
	} ZEND_HASH_FOREACH_END();
	return true;
}
PHP_FUNCTION(mb_check_encoding)
{
	zend_string *s = NULL, *en = NULL;
	HashTable *a = NULL;
	ZEND_PARSE_PARAMETERS_START(0, 2) Z_PARAM_OPTIONAL Z_PARAM_ARRAY_HT_OR_STR_OR_NULL(a, s) Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(2);
	RETURN_BOOL(a ? all_valid(a, e) : !s || valid(s, e));
}
PHP_FUNCTION(mb_scrub)
{
	zend_string *s, *en = NULL;
	ZEND_PARSE_PARAMETERS_START(1, 2) Z_PARAM_STR(s) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(2);
	text t = decode(s, e);
	RETVAL_STR(encode(t.c, t.n, e));
	efree(t.c);
}
PHP_FUNCTION(mb_ord)
{
	zend_string *s, *en = NULL;
	ZEND_PARSE_PARAMETERS_START(1, 2) Z_PARAM_STR(s) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(2);
	if (!ZSTR_LEN(s)) { zend_argument_must_not_be_empty_error(1); RETURN_THROWS(); }
	const unsigned char *p = (const unsigned char *)ZSTR_VAL(s);
	int32_t c = e->kind == BYTES ? *p : next(&p, p + ZSTR_LEN(s));
	if (c < 0) RETURN_FALSE;
	RETURN_LONG(c);
}
PHP_FUNCTION(mb_chr)
{
	zend_long c;
	zend_string *en = NULL;
	ZEND_PARSE_PARAMETERS_START(1, 2) Z_PARAM_LONG(c) Z_PARAM_OPTIONAL Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(2);
	if (c < 0 || c > 0x10ffff || (c >= 0xd800 && c < 0xe000)) RETURN_FALSE;
	uint32_t k = c;
	RETURN_STR(encode(&k, 1, e));
}
PHP_FUNCTION(mb_str_pad)
{
	zend_string *s, *p = NULL, *en = NULL;
	zend_long len, type = PHP_STR_PAD_RIGHT;
	ZEND_PARSE_PARAMETERS_START(2, 5) Z_PARAM_STR(s) Z_PARAM_LONG(len) Z_PARAM_OPTIONAL Z_PARAM_STR(p) Z_PARAM_LONG(type) Z_PARAM_STR_OR_NULL(en) ZEND_PARSE_PARAMETERS_END();
	ENC(5);
	if (p && !ZSTR_LEN(p)) { zend_argument_must_not_be_empty_error(3); RETURN_THROWS(); }
	if (type < 0 || type > 2) { zend_argument_value_error(4, "must be STR_PAD_LEFT, STR_PAD_RIGHT, or STR_PAD_BOTH"); RETURN_THROWS(); }
	text t = decode(s, e);
	if (len <= (zend_long)t.n) { efree(t.c); RETURN_STR_COPY(s); }
	if (len > 50000000) { efree(t.c); zend_argument_value_error(2, "is too large"); RETURN_THROWS(); }
	uint32_t space = ' ';
	text k = { &space, 1 };
	if (p) k = decode(p, e);
	size_t more = len - t.n, left = type == PHP_STR_PAD_LEFT ? more : type == PHP_STR_PAD_BOTH ? more / 2 : 0;
	uint32_t *o = safe_emalloc(len, 4, 0);
	for (size_t i = 0; i < left; i++) o[i] = k.c[i % k.n];
	memcpy(o + left, t.c, t.n * 4);
	for (size_t i = 0; i < more - left; i++) o[left + t.n + i] = k.c[i % k.n];
	RETVAL_STR(encode(o, len, e));
	efree(o); efree(t.c);
	if (p) efree(k.c);
}
