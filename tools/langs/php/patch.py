#!/usr/bin/env python3
"""The small changes to the source of PHP 8.5 for WASI: python3 patch.py <php-src>"""
import sys
def change(f, pairs):
    p = f"{sys.argv[1]}/{f}"
    s = open(p).read()
    if "IDLE" in s:
        return
    for a, b in pairs:
        assert s.count(a) == 1, (f, a)
        s = s.replace(a, b)
    open(p, "w").write(s)

# no way to switch stacks in WebAssembly
change("Zend/zend_fibers.c", [("	context->stack = zend_fiber_stack_allocate(stack_size);\n",
    '#ifdef __wasi__ /* IDLE */\n	zend_throw_error(NULL, "Fibers are not available in Idle Pro (generators are)");\n	return FAILURE;\n#endif\n'
    "	context->stack = zend_fiber_stack_allocate(stack_size);\n")])
# there is no mmap: the 2 MB pieces of memory come from aligned_alloc, and are given back whole
change("Zend/zend_alloc.c", [
    ("static void zend_mm_munmap(void *addr, size_t size)\n{\n", "static void zend_mm_munmap(void *addr, size_t size)\n{\n#ifdef __wasi__ /* IDLE */\n	free(addr);\n	return;\n#endif\n"),
    ("static void *zend_mm_chunk_alloc_int(size_t size, size_t alignment)\n{\n",
     "static void *zend_mm_chunk_alloc_int(size_t size, size_t alignment)\n{\n#ifdef __wasi__ /* IDLE */\n	{ void *m = aligned_alloc(alignment, size); if (m) memset(m, 0, size); return m; }\n#endif\n"),
    ("#ifndef _WIN32\n	zend_mm_munmap((char*)addr + new_size, old_size - new_size);", "#if !defined(_WIN32) && !defined(__wasi__)\n	zend_mm_munmap((char*)addr + new_size, old_size - new_size);"),
    ("static void *zend_mm_mmap_fixed(void *addr, size_t size)\n{\n", "static void *zend_mm_mmap_fixed(void *addr, size_t size)\n{\n#ifdef __wasi__ /* IDLE */\n	return NULL;\n#endif\n")])
# callbacks inside callbacks (array_map, __get, __toString…) use the stack of the browser, about 1 MB: PHP stops before it does
change("Zend/zend_execute_API.c", [
    ("zend_result zend_call_function(zend_fcall_info *fci, zend_fcall_info_cache *fci_cache) /* {{{ */\n{",
     """zend_result idle_call_function(zend_fcall_info *fci, zend_fcall_info_cache *fci_cache);
int idle_calls = 0;
zend_result zend_call_function(zend_fcall_info *fci, zend_fcall_info_cache *fci_cache) /* IDLE */
{
	if (idle_calls >= IDLE_CALLS && !EG(exception)) {
		zend_throw_error(NULL, "Maximum call stack size reached. Infinite recursion?");
		ZVAL_UNDEF(fci->retval);
		return SUCCESS;
	}
	idle_calls++;
	zend_result r = idle_call_function(fci, fci_cache);
	idle_calls--;
	return r;
}
zend_result idle_call_function(zend_fcall_info *fci, zend_fcall_info_cache *fci_cache)
{""")])
# random_int, random_bytes: the random numbers of the browser (there is no /dev/urandom)
change("ext/random/csprng.c", [("#elif defined(HAVE_ARC4RANDOM_BUF) && ((", "#elif defined(__wasi__) /* IDLE */ || defined(HAVE_ARC4RANDOM_BUF) && ((")])
