/* PHP for Idle Pro: the program that the app starts (php.wasm). It runs a file (or an interactive mode), tells the app where
   an error is, and feeds the debugger of host.js: PHP itself calls idle_statement before every statement.
   The messages on /.idle/ch are explained in host.head.js. Built by build.sh. */
#include "php.h"
#include "php_main.h"
#include "php_variables.h"
#include "SAPI.h"
#include "zend_closures.h"
#include "zend_enum.h"
#include "zend_exceptions.h"
#include "zend_extensions.h"
#include "zend_generators.h"
#include "zend_smart_str.h"
#include "ext/standard/info.h"
#include <fcntl.h>
#include <unistd.h>

#define IDLE_CASE_UPPER 0
#define IDLE_CASE_LOWER 1
#define IDLE_CASE_TITLE 2
#define IDLE_CASE_FOLD 3
#define IDLE_CASE_SIMPLE 4
#include "idle_arginfo.h"

static int out = -1, in = -1;
static bool debugging, busy;

/* --- the channel --- */
static void tell(char kind, smart_str *s)
{
	smart_str l = {0};
	smart_str_appendc(&l, kind);
	if (s->s) smart_str_append(&l, s->s);
	smart_str_appendc(&l, '\n');
	write(out, ZSTR_VAL(l.s), ZSTR_LEN(l.s));
	smart_str_free(&l);
	smart_str_free(s);
}
static char *receive(void)
{
	static char *b;
	static size_t size;
	size_t n = 0;
	for (;;) {
		if (n + 1 >= size) b = realloc(b, size = size ? size * 2 : 65536);
		ssize_t k = read(in, b + n, size - n - 1);
		if (k <= 0) break;
		n += k;
		if (b[n - 1] == '\n') { n--; break; }
	}
	b[n] = 0;
	return b;
}
/* a JSON string; what isn't UTF-8 becomes ? */
static void json(smart_str *o, const char *s, size_t n)
{
	smart_str_appendc(o, '"');
	for (size_t i = 0; i < n; i++) {
		unsigned char c = s[i];
		if (c == '"' || c == '\\') { smart_str_appendc(o, '\\'); smart_str_appendc(o, c); }
		else if (c < 32) { char u[8]; snprintf(u, sizeof u, "\\u%04x", c); smart_str_appends(o, u); }
		else if (c < 128) smart_str_appendc(o, c);
		else {
			size_t k = c >= 0xc2 && c < 0xe0 ? 1 : (c & 0xf0) == 0xe0 ? 2 : c >= 0xf0 && c < 0xf5 ? 3 : 0;
			bool good = k && i + k < n + 0 + (k ? 1 : 0) && i + k <= n - 1;
			for (size_t j = 1; good && j <= k; j++) good = (s[i + j] & 0xc0) == 0x80;
			if (!good) smart_str_appendc(o, '?');
			else { smart_str_appendl(o, s + i, k + 1); i += k; }
		}
	}
	smart_str_appendc(o, '"');
}
static const char *clean(const char *f) { while (*f == '/' || (*f == '.' && f[1] == '/')) f++; return f; }

/* --- values, as they'd be written in PHP --- */
#define LONGEST 600
static bool full(smart_str *o) { return o->s && ZSTR_LEN(o->s) > LONGEST; }
static void show(smart_str *o, zval *v, int deep);
static void items(smart_str *o, HashTable *h, int deep, bool object)
{
	zend_ulong i; zend_string *k; zval *v;
	bool list = !object && zend_array_is_list(h), any = false;
	if (GC_IS_RECURSIVE(h) || deep > 5) { smart_str_appends(o, "…"); return; }
	if (!(GC_FLAGS(h) & GC_IMMUTABLE)) GC_PROTECT_RECURSION(h);
	ZEND_HASH_FOREACH_KEY_VAL_IND(h, i, k, v) {
		if (Z_TYPE_P(v) == IS_UNDEF) continue;
		if (full(o)) break;
		if (any) smart_str_appends(o, ", ");
		any = true;
		if (object && k) {
			const char *c, *p; size_t n;
			zend_unmangle_property_name_ex(k, &c, &p, &n);
			smart_str_appendl(o, p, n); smart_str_appends(o, ": ");
		} else if (!list) {
			if (k) { zval t; ZVAL_STR(&t, k); show(o, &t, deep); } else smart_str_append_long(o, i);
			smart_str_appends(o, " => ");
		}
		show(o, v, deep + 1);
	} ZEND_HASH_FOREACH_END();
	if (!(GC_FLAGS(h) & GC_IMMUTABLE)) GC_UNPROTECT_RECURSION(h);
}
static void show(smart_str *o, zval *v, int deep)
{
	ZVAL_DEREF(v);
	switch (Z_TYPE_P(v)) {
		case IS_UNDEF: smart_str_appends(o, "(not set)"); break;
		case IS_NULL: smart_str_appends(o, "null"); break;
		case IS_FALSE: smart_str_appends(o, "false"); break;
		case IS_TRUE: smart_str_appends(o, "true"); break;
		case IS_LONG: smart_str_append_long(o, Z_LVAL_P(v)); break;
		case IS_DOUBLE: smart_str_append_double(o, Z_DVAL_P(v), (int)EG(precision), true); break;
		case IS_STRING: {
			size_t n = Z_STRLEN_P(v), most = LONGEST;
			smart_str_appendc(o, '"');
			for (size_t i = 0; i < n && i < most; i++) {
				char c = Z_STRVAL_P(v)[i];
				if (c == '\n') smart_str_appends(o, "\\n"); else if (c == '\t') smart_str_appends(o, "\\t"); else if (c == '\r') smart_str_appends(o, "\\r");
				else { if (c == '"' || c == '\\') smart_str_appendc(o, '\\'); smart_str_appendc(o, c); }
			}
			if (n > most) smart_str_appends(o, "…");
			smart_str_appendc(o, '"');
			break;
		}
		case IS_ARRAY: smart_str_appendc(o, '['); items(o, Z_ARRVAL_P(v), deep, false); smart_str_appendc(o, ']'); break;
		case IS_RESOURCE: smart_str_append_printf(o, "resource(%s)", zend_rsrc_list_get_rsrc_type(Z_RES_P(v)) ? zend_rsrc_list_get_rsrc_type(Z_RES_P(v)) : "closed"); break;
		case IS_OBJECT: {
			zend_object *x = Z_OBJ_P(v);
			if (x->ce->ce_flags & ZEND_ACC_ENUM) {
				smart_str_append(o, x->ce->name); smart_str_appends(o, "::"); smart_str_append(o, Z_STR_P(zend_enum_fetch_case_name(x)));
				break;
			}
			if (x->ce == zend_ce_closure) { smart_str_appends(o, "Closure"); break; }
			if (x->ce->ce_flags & ZEND_ACC_ANON_CLASS) smart_str_appends(o, "class@anonymous"); else smart_str_append(o, x->ce->name);
			if (deep > 3) { smart_str_appends(o, " {…}"); break; }
			/* the classes of PHP (DateTime, ArrayObject) tell what they hold; the ones of the program don't run their code for this */
			zend_class_entry *base = x->ce;
			while (base->type == ZEND_USER_CLASS && base->parent) base = base->parent;
			smart_str_appends(o, " {");
			if (GC_IS_RECURSIVE(x)) smart_str_appends(o, "…");
			else {
				GC_PROTECT_RECURSION(x);
				if (zend_object_is_lazy(x)) smart_str_appends(o, "lazy");
				else if (base->type == ZEND_INTERNAL_CLASS && !zend_class_implements_interface(x->ce, zend_ce_throwable) && (!x->ce->__debugInfo || x->ce->__debugInfo->type == ZEND_INTERNAL_FUNCTION)) {
					HashTable *h = zend_get_properties_for(v, ZEND_PROP_PURPOSE_DEBUG);
					if (h) { items(o, h, deep, true); zend_release_properties(h); }
				} else {
					HashTable *h = x->handlers->get_properties(x);
					if (h) items(o, h, deep, true);
				}
				GC_UNPROTECT_RECURSION(x);
			}
			smart_str_appendc(o, '}');
			break;
		}
		default: smart_str_appends(o, zend_zval_type_name(v));
	}
}
static const char *type(zval *v)
{
	ZVAL_DEREF(v);
	if (Z_TYPE_P(v) != IS_OBJECT) return Z_TYPE_P(v) == IS_UNDEF ? "" : zend_zval_type_name(v);
	return Z_OBJCE_P(v)->ce_flags & ZEND_ACC_ANON_CLASS ? "class@anonymous" : ZSTR_VAL(Z_OBJCE_P(v)->name);
}
static void variable(smart_str *o, bool *any, const char *pre, const char *name, size_t n, zval *v)
{
	smart_str s = {0}, t = {0};
	show(&s, v, 0);
	if (ZSTR_LEN(s.s) > LONGEST) {
		size_t k = LONGEST;
		while (k && (ZSTR_VAL(s.s)[k] & 0xc0) == 0x80) k--;
		ZSTR_LEN(s.s) = k;
		smart_str_appends(&s, "…");
	}
	if (*any) smart_str_appendc(o, ',');
	*any = true;
	smart_str_appends(&t, pre); smart_str_appendl(&t, name, n);
	smart_str_appendc(o, '['); json(o, ZSTR_VAL(t.s), ZSTR_LEN(t.s));
	smart_str_appendc(o, ','); json(o, type(v), strlen(type(v)));
	smart_str_appendc(o, ','); json(o, ZSTR_VAL(s.s), ZSTR_LEN(s.s));
	smart_str_appendc(o, ']');
	smart_str_free(&s); smart_str_free(&t);
}

/* --- the debugger --- */
static bool ours(zend_execute_data *x) { return x->func && ZEND_USER_CODE(x->func->type) && strncmp(ZSTR_VAL(x->func->op_array.filename), "/.idle", 6) && !strstr(ZSTR_VAL(x->func->op_array.filename), " : eval"); }
static int frames(zend_execute_data *x) { int n = 0; for (; x; x = x->prev_execute_data) if (ours(x)) n++; return n; }
static void name(smart_str *o, zend_execute_data *x)
{
	zend_op_array *f = &x->func->op_array;
	if (!f->function_name) {
		int k = ZEND_CALL_KIND(x);
		smart_str_appends(o, k == ZEND_CALL_TOP_CODE && !x->prev_execute_data ? "{main}" : clean(ZSTR_VAL(f->filename)));
		return;
	}
	if (f->fn_flags & ZEND_ACC_CLOSURE) { smart_str_appends(o, "{closure}"); return; }
	if (f->scope) {
		smart_str_appends(o, f->scope->ce_flags & ZEND_ACC_ANON_CLASS ? "class@anonymous" : ZSTR_VAL(f->scope->name));
		smart_str_appends(o, Z_TYPE(x->This) == IS_OBJECT ? "->" : "::");
	}
	smart_str_append(o, f->function_name);
}
static void snapshot(smart_str *o, zend_execute_data *x)
{
	zend_op_array *f = &x->func->op_array;
	smart_str n = {0};
	bool any = false, main = !f->function_name;
	int depth = frames(x);
	smart_str_appends(o, "{\"file\":"); json(o, clean(ZSTR_VAL(f->filename)), strlen(clean(ZSTR_VAL(f->filename))));
	name(&n, x); smart_str_0(&n);
	smart_str_append_printf(o, ",\"line\":%u,\"depth\":%d,\"raw\":%d,\"func\":", x->opline->lineno, depth, depth);
	json(o, ZSTR_VAL(n.s), ZSTR_LEN(n.s));
	smart_str_free(&n);
	smart_str_appends(o, ",\"locals\":[");
	if (Z_TYPE(x->This) == IS_OBJECT) {
		zend_object *t = Z_OBJ(x->This);
		variable(o, &any, "", "$this", 5, &x->This);
		if (!zend_object_is_lazy(t)) {
			zend_string *k; zval *v;
			ZEND_HASH_FOREACH_STR_KEY_VAL_IND(t->handlers->get_properties(t), k, v) {
				if (!k || Z_TYPE_P(v) == IS_UNDEF) continue;
				const char *c, *p; size_t l;
				zend_unmangle_property_name_ex(k, &c, &p, &l);
				variable(o, &any, "$this->", p, l, v);
			} ZEND_HASH_FOREACH_END();
		}
	}
	for (int i = 0; i < f->last_var; i++) {
		zval *v = ZEND_CALL_VAR_NUM(x, i);
		if (Z_TYPE_P(v) == IS_INDIRECT) v = Z_INDIRECT_P(v);
		if (Z_TYPE_P(v) == IS_UNDEF || zend_string_equals_literal(f->vars[i], "this")) continue;
		if (main && (zend_string_equals_literal(f->vars[i], "argv") || zend_string_equals_literal(f->vars[i], "argc"))) continue;
		variable(o, &any, "$", ZSTR_VAL(f->vars[i]), ZSTR_LEN(f->vars[i]), v);
	}
	smart_str_appends(o, "],\"globals\":[");
	any = false;
	zend_string *k; zval *v; zend_constant *c;
	ZEND_HASH_FOREACH_STR_KEY_VAL_IND(&EG(symbol_table), k, v) {
		if (!k || Z_TYPE_P(v) == IS_UNDEF || ZSTR_VAL(k)[0] == '_' || zend_string_equals_literal(k, "argv") || zend_string_equals_literal(k, "argc") || zend_string_equals_literal(k, "GLOBALS")) continue;
		if (main) { bool seen = false; for (int i = 0; i < f->last_var && !seen; i++) seen = zend_string_equals(f->vars[i], k); if (seen) continue; }
		variable(o, &any, "$", ZSTR_VAL(k), ZSTR_LEN(k), v);
	} ZEND_HASH_FOREACH_END();
	ZEND_HASH_REVERSE_FOREACH_PTR(EG(zend_constants), c) {
		if (ZEND_CONSTANT_MODULE_NUMBER(c) != PHP_USER_CONSTANT) break;
		variable(o, &any, "", ZSTR_VAL(c->name), ZSTR_LEN(c->name), &c->value);
	} ZEND_HASH_FOREACH_END();
	smart_str_appends(o, "],\"stack\":[");
	int count = 0;
	for (zend_execute_data *y = x; y && count < 100; y = y->prev_execute_data) {
		if (!ours(y)) continue;
		smart_str t = {0};
		const char *p = clean(ZSTR_VAL(y->func->op_array.filename));
		name(&t, y);
		if (count++) smart_str_appendc(o, ',');
		smart_str_appendc(o, '['); json(o, ZSTR_VAL(t.s), ZSTR_LEN(t.s));
		smart_str_append_printf(o, ",%u,", y->opline->lineno); json(o, p, strlen(p));
		smart_str_appendc(o, ']');
		smart_str_free(&t);
	}
	smart_str_appends(o, "]}");
}
static zend_string *undefined;      /* the first variable that isn't there, while an expression is worked out */
/* the value of an expression (or of a statement) where the program is now; false = it failed, and v has the message */
static bool evaluate(const char *text, zval *v)
{
	zend_execute_data *x = EG(current_execute_data);
	const zend_op *at = x ? x->opline : NULL, *before = EG(opline_before_exception);
	int reporting = EG(error_reporting);
	uint32_t options = CG(compiler_options);
	bool failed = false, was = busy;
	busy = true;
	CG(compiler_options) &= ~ZEND_COMPILE_EXTENDED_STMT;
	size_t length = strlen(text);
	while (length && (text[length - 1] == ';' || isspace((unsigned char)text[length - 1]))) length--;
	/* first as an expression, then as a statement */
	for (int turn = 0; turn < 2; turn++) {
		char *code;
		if (turn) spprintf(&code, 0, "%s;", text); else spprintf(&code, 0, "(%.*s\n)", (int)length, text);
		ZVAL_NULL(v);
		failed = false;
		zend_try { zend_eval_string(code, turn ? NULL : v, x ? "/.idle/eval" : "php shell code"); }
		zend_catch { failed = true; EG(current_execute_data) = x; ZVAL_STRING(v, "a fatal error"); }
		zend_end_try();
		efree(code);
		if (EG(exception)) {
			zend_object *e = EG(exception);
			bool parse = e->ce == zend_ce_parse_error;
			zval m, *t, r;
			ZVAL_OBJ(&m, e);
			t = zend_read_property_ex(zend_get_exception_base(e), e, ZSTR_KNOWN(ZEND_STR_MESSAGE), true, &r);
			zend_string *s = zval_get_string(t);
			zval_ptr_dtor(v);
			if (parse) ZVAL_STR(v, zend_string_copy(s));
			else ZVAL_STR(v, strpprintf(0, "%s: %s", ZSTR_VAL(e->ce->name), ZSTR_VAL(s)));
			zend_string_release(s);
			failed = true;
			zend_clear_exception();
			if (parse && !turn) { zval_ptr_dtor(v); continue; }
		}
		break;
	}
	if (undefined) {
		if (!failed) { zval_ptr_dtor(v); ZVAL_STR(v, undefined); failed = true; } else zend_string_release(undefined);
		undefined = NULL;
	}
	if (x) x->opline = at;
	EG(opline_before_exception) = before;
	EG(error_reporting) = reporting;
	CG(compiler_options) = options;
	busy = was;
	return !failed;
}

static struct { bool on; int raw; int n; struct { char *file; uint32_t *lines; int count; } f[64]; uint32_t bits[2048]; } fast;
static void go_fast(char *m)
{
	fast.on = true;
	fast.n = 0;
	memset(fast.bits, 0, sizeof fast.bits);
	char *p = strchr(m, '\t');
	if (!p) return;
	fast.raw = atoi(p + 1);
	p = strchr(p + 1, '\t');
	while (p && fast.n < 64) {
		char *f = p + 1, *l = strchr(f, '\t');
		if (!l) break;
		*l++ = 0;
		p = strchr(l, '\t');
		if (p) *p = 0;
		int i = fast.n++;
		fast.f[i].file = strdup(f);
		fast.f[i].lines = NULL;
		fast.f[i].count = 0;
		for (char *t = strtok(l, ","); t; t = strtok(NULL, ",")) {
			uint32_t k = atoi(t);
			fast.f[i].lines = realloc(fast.f[i].lines, sizeof(uint32_t) * (fast.f[i].count + 1));
			fast.f[i].lines[fast.f[i].count++] = k;
			fast.bits[k / 32 % 2048] |= 1u << (k % 32);
		}
	}
}
static bool wanted(zend_execute_data *x)
{
	uint32_t k = x->opline->lineno;
	if (fast.bits[k / 32 % 2048] & 1u << (k % 32)) {
		const char *f = clean(ZSTR_VAL(x->func->op_array.filename));
		for (int i = 0; i < fast.n; i++) if (!strcmp(fast.f[i].file, f)) for (int j = 0; j < fast.f[i].count; j++) if (fast.f[i].lines[j] == k) return true;
	}
	if (fast.raw < 0) return false;
	int n = 0;
	for (; x; x = x->prev_execute_data) if (ours(x) && ++n > fast.raw) return false;
	return true;
}
static void idle_statement(zend_execute_data *x)
{
	static struct { zend_execute_data *x; zend_function *f; const zend_op *op; } seen[256];
	if (!debugging || busy) return;
	if (fast.on && !wanted(x)) return;
	if (!ours(x)) return;
	/* the other statements of a line that was already told (also after the calls it made) */
	const zend_op *op = x->opline;
	int d = frames(x) % 256;
	bool same = seen[d].x == x && seen[d].f == x->func && op > seen[d].op && op->lineno == seen[d].op->lineno;
	seen[d].x = x; seen[d].f = x->func; seen[d].op = op;
	if (same) return;
	fast.on = false;
	busy = true;
	smart_str s = {0};
	snapshot(&s, x);
	tell('L', &s);
	for (;;) {
		char *r = receive();
		if (!strncmp(r, "eval:", 5)) {
			zval v;
			smart_str o = {0}, t = {0};
			char *text = strdup(r + 5);
			bool good = evaluate(text, &v);
			free(text);
			if (good) show(&t, &v, 0); else smart_str_append(&t, Z_STR(v));
			smart_str_0(&t);
			smart_str_appendc(&o, '['); json(&o, t.s ? ZSTR_VAL(t.s) : "", t.s ? ZSTR_LEN(t.s) : 0);
			smart_str_appends(&o, good ? ",false," : ",true,");
			if (good) snapshot(&o, x); else smart_str_appends(&o, "null");
			smart_str_appendc(&o, ']');
			zval_ptr_dtor(&v);
			smart_str_free(&t);
			tell('V', &o);
			continue;
		}
		if (!strcmp(r, "stop")) _Exit(0);
		if (!strncmp(r, "fast:", 5)) go_fast(r);
		break;
	}
	busy = false;
}
static zend_extension idle_extension = {
	.name = "Idle", .version = "1", .author = "", .URL = "", .copyright = "", .statement_handler = idle_statement, .resource_number = -1
};

/* --- errors: the place of the first one that stops the program goes to the app --- */
static void (*php_errors)(int, zend_string *, const uint32_t, zend_string *);
static void idle_errors(int kind, zend_string *file, const uint32_t line, zend_string *message)
{
	static bool told;
	const int fatal = E_ERROR | E_PARSE | E_CORE_ERROR | E_COMPILE_ERROR | E_USER_ERROR | E_RECOVERABLE_ERROR;
	if ((kind & fatal) && file && !busy && !told) {
		const char *m = ZSTR_VAL(message), *f = clean(ZSTR_VAL(file)), *e = strchr(m, '\n');
		size_t n = e ? (size_t)(e - m) : ZSTR_LEN(message);
		smart_str s = {0}, t = {0};
		told = true;
		/* "Uncaught TypeError: … in /a.php:3" → "TypeError: …" */
		if (!strncmp(m, "Uncaught ", 9)) {
			m += 9; n -= 9;
			smart_str in = {0};
			smart_str_append_printf(&in, " in %s:%u", ZSTR_VAL(file), line);
			smart_str_0(&in);
			const char *k = strstr(m, ZSTR_VAL(in.s));
			if (k && (size_t)(k - m) < n) n = k - m;
			smart_str_free(&in);
		}
		for (size_t i = 0; i < n; i++) if (!(m[i] == '/' && i > 3 && !strncmp(m + i - 4, " in ", 4))) smart_str_appendc(&t, m[i]);
		smart_str_0(&t);
		smart_str_appendc(&s, '['); json(&s, f, strlen(f));
		smart_str_append_printf(&s, ",%u,", line); json(&s, ZSTR_VAL(t.s), ZSTR_LEN(t.s));
		smart_str_appendc(&s, ']');
		smart_str_free(&t);
		tell('E', &s);
	}
	if (busy && !(kind & fatal)) {
		if (!undefined && !strncmp(ZSTR_VAL(message), "Undefined ", 10)) undefined = zend_string_copy(message);
		return;
	}
	php_errors(kind, file, line, message);
}

/* --- input --- */
static zend_string *line_of_input(void)
{
	smart_str l = {0};
	char b[1024];
	for (;;) {
		ssize_t k = read(0, b, sizeof b);
		if (k <= 0) { if (!l.s) return NULL; break; }
		smart_str_appendl(&l, b, k);
		if (b[k - 1] == '\n') { ZSTR_LEN(l.s)--; break; }
	}
	smart_str_0(&l);
	return l.s;
}
PHP_FUNCTION(readline)
{
	char *p = NULL;
	size_t n;
	ZEND_PARSE_PARAMETERS_START(0, 1) Z_PARAM_OPTIONAL Z_PARAM_STRING_OR_NULL(p, n) ZEND_PARSE_PARAMETERS_END();
	if (p) write(1, p, n);
	zend_string *l = line_of_input();
	if (!l) RETURN_FALSE;
	RETURN_STR(l);
}
PHP_FUNCTION(readline_add_history)
{
	zend_string *s;
	ZEND_PARSE_PARAMETERS_START(1, 1) Z_PARAM_STR(s) ZEND_PARSE_PARAMETERS_END();
	RETURN_TRUE;
}

static PHP_MINIT_FUNCTION(idle) { register_idle_symbols(module_number); return SUCCESS; }
static zend_module_entry idle_module = { STANDARD_MODULE_HEADER, "mbstring", ext_functions, PHP_MINIT(idle), NULL, NULL, NULL, NULL, PHP_VERSION, STANDARD_MODULE_PROPERTIES };

static size_t idle_write(const char *s, size_t n)
{
	size_t done = 0;
	while (done < n) { ssize_t k = write(1, s + done, n - done); if (k <= 0) break; done += k; }
	return n;
}
static void idle_header(sapi_header_struct *h, void *c) {}
static char *idle_cookies(void) { return NULL; }
static void idle_variables(zval *a)
{
	char *f = SG(request_info).path_translated ? SG(request_info).path_translated : "";
	php_import_environment_variables(a);
	php_register_variable("PHP_SELF", f, a);
	php_register_variable("SCRIPT_NAME", f, a);
	php_register_variable("SCRIPT_FILENAME", f, a);
	php_register_variable("PATH_TRANSLATED", f, a);
}
static void idle_log(const char *m, int k) { fprintf(stderr, "%s\n", m); }
static int idle_startup(sapi_module_struct *m) { return php_module_startup(m, &idle_module); }
static sapi_module_struct idle_sapi = {
	"cli", "Idle Pro", idle_startup, php_module_shutdown_wrapper, NULL, NULL, idle_write, NULL, NULL, NULL, php_error, NULL, NULL,
	idle_header, NULL, idle_cookies, idle_variables, idle_log, NULL, NULL, STANDARD_SAPI_MODULE_PROPERTIES
};

static void handle(const char *n, const char *path, const char *mode)
{
	zend_constant c;
	php_stream *s = php_stream_open_wrapper_ex(path, mode, 0, NULL, NULL);
	if (!s) return;
	s->flags |= PHP_STREAM_FLAG_NO_RSCR_DTOR_CLOSE;
	php_stream_to_zval(s, &c.value);
	Z_CONSTANT_FLAGS(c.value) = 0;
	c.name = zend_string_init_interned(n, strlen(n), 0);
	zend_register_constant(&c);
}

/* php -a: the value of every expression is shown, like the consoles of the other languages */
static void interactive(void)
{
	smart_str all = {0};
	for (;;) {
		const char *p = all.s ? "php * " : "php > ";
		write(1, p, 6);
		zend_string *l = line_of_input();
		if (!l) break;
		if (!all.s && (zend_string_equals_literal(l, "exit") || zend_string_equals_literal(l, "quit") || zend_string_equals_literal(l, "exit;"))) { zend_string_release(l); break; }
		bool empty = !ZSTR_LEN(l);
		if (all.s) smart_str_appendc(&all, '\n');
		smart_str_append(&all, l);
		zend_string_release(l);
		smart_str_0(&all);
		if (!all.s || !ZSTR_LEN(all.s)) { smart_str_free(&all); continue; }
		/* an open block or string: more lines */
		zval v;
		char *code = ZSTR_VAL(all.s);
		while (isspace((unsigned char)*code)) code++;
		if (!strncmp(code, "<?php", 5)) code += 5;
		if (!code[strspn(code, " \t\n;")]) { smart_str_free(&all); continue; }
		bool good = evaluate(code, &v);
		if (!good && !empty && Z_TYPE(v) == IS_STRING && (strstr(Z_STRVAL(v), "unexpected end of file") || strstr(Z_STRVAL(v), "Unclosed") || strstr(Z_STRVAL(v), "unexpected token \";\""))) {
			zval_ptr_dtor(&v);
			continue;
		}
		if (good) {
			if (Z_TYPE(v) != IS_NULL) {
				smart_str t = {0};
				show(&t, &v, 0); smart_str_0(&t);
				printf("=> %s\n", ZSTR_VAL(t.s)); fflush(stdout);
				smart_str_free(&t);
			}
		} else { fprintf(stderr, "%s\n", Z_STRVAL(v)); }
		zval_ptr_dtor(&v);
		smart_str_free(&all);
		if (EG(flags) & EG_FLAGS_IN_SHUTDOWN) break;
	}
}

int main(int argc, char **argv)
{
	const char *d = getenv("IDLE_DEBUG"), *zone = getenv("IDLE_ZONE"), *dir = getenv("IDLE_DIR"), *more = getenv("IDLE_INI"), *job = getenv("IDLE_JOB");
	static char ini[2000];
	bool shell = argc < 2, bad = false;
	int code = 0;
	debugging = d && *d == '1';
	out = open("/.idle/ch", O_WRONLY);
	in = open("/.idle/ch", O_RDONLY);
	snprintf(ini, sizeof ini, "html_errors=0\nregister_argc_argv=1\nimplicit_flush=1\noutput_buffering=0\nmax_execution_time=0\nmax_input_time=-1\n"
		"display_errors=stderr\nlog_errors=0\nerror_reporting=30719\nzend.exception_ignore_args=0\nmemory_limit=256M\nopcache.enable=0\nsys_temp_dir=/tmp\ndate.timezone=\"%s\"\n%s\n",
		zone && *zone ? zone : "UTC", more ? more : "");      /* IDLE_INI: only for the tests */
	bool lint = job && !strcmp(job, "lint"), line = job && !strcmp(job, "line");      /* php -l file, php -r code */
	unsetenv("IDLE_JOB"); unsetenv("IDLE_DEBUG"); unsetenv("IDLE_ZONE"); unsetenv("IDLE_DIR"); unsetenv("IDLE_INI");
	if (dir && *dir) chdir(dir);
	sapi_startup(&idle_sapi);
	idle_sapi.ini_entries = ini;
	idle_sapi.executable_location = argv[0];
	idle_sapi.phpinfo_as_text = 1;
	if (idle_sapi.startup(&idle_sapi) == FAILURE) return 1;
	if (debugging) zend_register_extension(&idle_extension, NULL);
	SG(options) |= SAPI_OPTION_NO_CHDIR;
	static char *nobody[] = { "php shell code", NULL };
	SG(request_info).argc = shell ? 1 : argc - 1;
	SG(request_info).argv = shell ? nobody : argv + 1;
	SG(request_info).path_translated = shell || line ? NULL : argv[1];
	char *text = line ? argv[1] : NULL;
	if (line) argv[1] = "Standard input code";
	if (php_request_startup() == FAILURE) return 1;
	SG(request_info).no_headers = 1;
	php_errors = zend_error_cb;
	zend_error_cb = idle_errors;
	if (debugging) CG(compiler_options) |= ZEND_COMPILE_EXTENDED_STMT;
	zend_first_try {
		handle("STDIN", "php://stdin", "rb");
		handle("STDOUT", "php://stdout", "wb");
		handle("STDERR", "php://stderr", "wb");
		if (shell) interactive();
		else if (line) zend_eval_string_ex(text, NULL, "Command line code", true);
		else if (lint) {
			zend_file_handle f;
			CG(skip_shebang) = true;
			zend_stream_init_filename(&f, argv[1]);
			bad = php_lint_script(&f) == FAILURE;
			zend_destroy_file_handle(&f);
			php_printf("%s %s\n", bad ? "Errors parsing" : "No syntax errors detected in", argv[1][0] == '/' ? argv[1] + 1 : argv[1]);
		}
		else {
			zend_file_handle f;
			CG(skip_shebang) = true;
			zend_stream_init_filename(&f, argv[1]);
			f.primary_script = 1;
			php_execute_script(&f);
			zend_destroy_file_handle(&f);
		}
	} zend_end_try();
	code = EG(exit_status);
	zend_first_try { php_request_shutdown(NULL); } zend_end_try();
	if (EG(exit_status)) code = EG(exit_status);
	fflush(stdout);
	if (bad) code = 255;
	_Exit(code);
}
