// MARK: - The Python that runs the tests (Testing.swift), in the kernel "__tests__" of Pyodide
//
// Generated from tools/test_runner.py (edit that file, then run: python3 tools/test_runner_embed.py).
// It prints pytest's report, then one line "@@IDLE-TESTS@@{json}" with every test (outcome, duration, message,
// traceback, line of the failure, captured output) and what was collected. Without pytest it uses unittest.
// Modes: run, collect, coverage (+ the lines run of the folder's code: coverage.py or a tracer of ours) and
// debug (under the debugger of the app: the results go to /tmp/idle_tests_debug.json, read by TestStore).

extension TestStore {
    static let runner = #"""
import sys, os, json, time, traceback, importlib, importlib.util, io, types

# mode: "run", "collect", "coverage" (the lines of the folder's code that the tests ran) or "debug" (inside the
# debugger of Idle Pro: the output goes to the terminal, the results to a file read afterwards by the app)
_IDLE_DEBUG_RESULTS = "/tmp/idle_tests_debug.json"

def _idle_tests_main(ws, args, mode):
    os.chdir(ws)
    if ws not in sys.path:
        sys.path.insert(0, ws)
    sys.dont_write_bytecode = True
    # the code of the folder is imported fresh at every run (a module changed in the editor is read again)
    for n, m in list(sys.modules.items()):
        f = getattr(m, "__file__", None) or ""
        if f.startswith(ws + os.sep) or n == "conftest" or n.startswith("conftest."):
            del sys.modules[n]
    res = {"engine": "", "mode": mode, "tests": [], "collected": [], "error": None, "exit": 0}
    if mode == "debug":
        try:
            os.remove(_IDLE_DEBUG_RESULTS)
        except Exception:
            pass
    try:
        import pytest
        have = True
    except Exception:
        have = False
    cov = _cov_start(ws) if mode == "coverage" else None
    t0 = time.time()
    try:
        if have:
            _with_pytest(pytest, ws, args, mode, res)
        else:
            _with_unittest(ws, args, mode, res)
    finally:
        if cov is not None:
            res["coverage"] = _cov_stop(ws, cov)
    res["duration"] = time.time() - t0
    if mode == "debug":
        with open(_IDLE_DEBUG_RESULTS, "w") as f:
            f.write(json.dumps(res, ensure_ascii=True))
        return
    print()
    print("@@IDLE-TESTS@@" + json.dumps(res, ensure_ascii=True))


# --- coverage: coverage.py when Pyodide has it, otherwise a small tracer of our own (lines run / lines that can run)
def _is_test_path(p):
    n = os.path.basename(p)
    return n.startswith("test_") or n.endswith("_test.py") or n == "conftest.py"

def _source_files(ws):
    out = []
    for root, dirs, names in os.walk(ws):
        dirs[:] = sorted(d for d in dirs if not d.startswith(".") and d not in ("__pycache__", "node_modules", "venv", ".venv", "extensions"))
        for n in sorted(names):
            if n.endswith(".py") and not _is_test_path(n):
                out.append(os.path.join(root, n))
    return out

class _LineTracer:
    def __init__(self, ws):
        self.prefix = ws + os.sep
        self.hits = {}
        self.old = None

    def call(self, frame, event, arg):
        f = frame.f_code.co_filename
        if not f.startswith(self.prefix) or _is_test_path(f):
            return None
        self.hits.setdefault(f, set()).add(frame.f_lineno)
        return self.line

    def line(self, frame, event, arg):
        if event == "line":
            self.hits.setdefault(frame.f_code.co_filename, set()).add(frame.f_lineno)
        return self.line

def _code_lines(path):
    with open(path, encoding="utf-8", errors="replace") as fh:
        src = fh.read()
    code = compile(src, path, "exec")
    lines, stack = set(), [code]
    while stack:
        c = stack.pop()
        for _, _, ln in c.co_lines():
            if ln:
                lines.add(ln)
        stack.extend(k for k in c.co_consts if isinstance(k, types.CodeType))
    # a docstring alone isn't a line to run (coverage.py doesn't count it either)
    try:
        import ast
        for node in ast.walk(ast.parse(src)):
            body = getattr(node, "body", None)
            if isinstance(body, list) and body and isinstance(body[0], ast.Expr) and isinstance(getattr(body[0], "value", None), ast.Constant) and isinstance(body[0].value.value, str):
                for ln in range(body[0].lineno, (body[0].end_lineno or body[0].lineno) + 1):
                    lines.discard(ln)
    except Exception:
        pass
    return lines

def _cov_start(ws):
    try:
        import coverage
        c = coverage.Coverage(data_file=None, source=[ws], config_file=False,
                              omit=["*/test_*.py", "*/*_test.py", "*/conftest.py"])
        c.start()
        return ("coverage " + coverage.__version__, c)
    except Exception:
        t = _LineTracer(ws)
        t.old = sys.gettrace()
        sys.settrace(t.call)
        return ("built-in line tracer (coverage.py isn't available offline yet)", t)

def _cov_stop(ws, cov):
    engine, c = cov
    files = {}
    if isinstance(c, _LineTracer):
        sys.settrace(c.old)
        for full in _source_files(ws):
            try:
                can = _code_lines(full)
            except Exception:
                continue
            hit = c.hits.get(full, set()) & can
            # only the code the tests used (a script of the folder never imported isn't "0% covered"), with lines to run
            if hit and can:
                files[_rel(ws, full)] = [sorted(hit), sorted(can - hit)]
    else:
        try:
            c.stop()
        except Exception:
            pass
        try:
            measured = set(os.path.realpath(f) for f in c.get_data().measured_files())
        except Exception:
            measured = None
        for full in _source_files(ws):
            if measured is not None and os.path.realpath(full) not in measured:
                continue
            try:
                _, stmts, _, missing, _ = c.analysis2(full)
            except Exception:
                continue
            miss = set(missing)
            run = sorted(s for s in stmts if s not in miss)
            if run and stmts:
                files[_rel(ws, full)] = [run, sorted(miss)]
    return {"engine": engine, "files": files}

def _rel(ws, p):
    p = str(p or "")
    if p.startswith(ws + os.sep):
        p = p[len(ws) + 1:]
    return p.replace(os.sep, "/")

# the line of the test file where it failed (the last frame in that file), like the message of VS Code
def _line_in(ws, longrepr, testfile):
    best = None
    try:
        for e in longrepr.reprtraceback.reprentries:
            loc = getattr(e, "reprfileloc", None)
            if loc is not None and _rel(ws, loc.path) == testfile:
                best = loc.lineno
    except Exception:
        pass
    return best

def _with_pytest(pytest, ws, args, mode, res):
    res["engine"] = "pytest " + pytest.__version__
    out = {}
    collected = []

    class Plugin:
        # Stop in the debugger: pytest itself reports the test as skipped (not "FAILED … _DebugStop")
        @pytest.hookimpl(hookwrapper=True)
        def pytest_runtest_makereport(self, item, call):
            outcome = yield
            if call.excinfo is not None and type(call.excinfo.value).__name__ == "_DebugStop":
                rep = outcome.get_result()
                rep.outcome = "skipped"
                rep.longrepr = (str(item.path), (item.location[1] or 0) + 1, "stopped in the debugger")

        def pytest_collection_modifyitems(self, session, config, items):
            for it in items:
                fs, ln, _ = it.location
                collected.append({"id": it.nodeid, "file": _rel(ws, fs), "line": (ln or 0) + 1, "name": it.name})

        def pytest_collectreport(self, report):
            if report.failed:
                r = out.setdefault(report.nodeid or "(collection)", {"id": report.nodeid, "outcome": "errored", "duration": 0.0,
                    "message": "", "details": "", "file": report.nodeid.split("::")[0], "line": 0, "errorLine": 0,
                    "errorFile": "", "output": ""})
                text = str(report.longrepr)
                if "_DebugStop" in text:
                    r["outcome"] = "skipped"
                    r["message"] = "stopped in the debugger"
                    return
                r["details"] = text
                lines = [l for l in text.splitlines() if l.strip()]
                r["message"] = (lines[-1] if lines else "Collection error").strip()[:300]
                crash = getattr(report.longrepr, "reprcrash", None)
                if crash is not None:
                    r["errorLine"] = crash.lineno or 0
                    r["errorFile"] = _rel(ws, crash.path)
                else:
                    # "test_x.py:3: in <module>": the line of the file that failed to import
                    f = r["file"]
                    for l in text.splitlines():
                        if l.startswith(f + ":") and l[len(f) + 1:].split(":")[0].isdigit():
                            r["errorLine"] = int(l[len(f) + 1:].split(":")[0])
                            r["errorFile"] = f

        def pytest_runtest_logreport(self, report):
            fs, ln, _ = report.location
            r = out.get(report.nodeid)
            if r is None:
                r = {"id": report.nodeid, "outcome": "passed", "duration": 0.0, "message": "", "details": "",
                     "file": _rel(ws, fs), "line": (ln or 0) + 1, "errorLine": 0, "errorFile": "", "output": ""}
                out[report.nodeid] = r
            r["duration"] += report.duration or 0.0
            xf = getattr(report, "wasxfail", None)
            if report.outcome == "failed" and "_DebugStop" in str(report.longrepr):
                # Stop pressed in the debugger: not a failure of the test
                r["outcome"] = "skipped"
                r["message"] = "stopped in the debugger"
                return
            if report.outcome == "failed":
                r["outcome"] = "failed" if report.when == "call" else "errored"
                r["details"] = (r["details"] + "\n" if r["details"] else "") + str(report.longrepr)
                crash = getattr(report.longrepr, "reprcrash", None)
                if crash is not None:
                    r["message"] = (crash.message or "").strip()[:2000]
                    r["errorLine"] = crash.lineno or 0
                    r["errorFile"] = _rel(ws, crash.path)
                mine = _line_in(ws, report.longrepr, r["file"])
                if mine:
                    r["errorLine"], r["errorFile"] = mine, r["file"]
                else:
                    lines = [l for l in str(report.longrepr).splitlines() if l.strip()]
                    r["message"] = (lines[-1] if lines else "failed").strip()[:2000]
                if report.when != "call":
                    r["message"] = "error in " + report.when + ": " + r["message"]
            elif report.outcome == "skipped" and r["outcome"] == "passed":
                r["outcome"] = "skipped"
                lr = report.longrepr
                if isinstance(lr, tuple) and len(lr) == 3:
                    r["message"] = str(lr[2])
                if xf is not None:
                    r["message"] = "expected to fail" + (": " + xf if xf else "")
            for name, text in getattr(report, "sections", []):
                if report.when in name and ("stdout" in name or "stderr" in name):
                    r["output"] += text

    # in the debugger print() goes straight to the terminal (like the debugger of VS Code)
    argv = list(args) + ["-p", "no:cacheprovider", "-p", "no:faulthandler", "--color=no",
                         "--capture=no" if mode == "debug" else "--capture=sys",
                         "--continue-on-collection-errors", "-o", "console_output_style=classic", "-rfE"]
    if mode == "collect":
        argv += ["--collect-only", "-q"]
    else:
        argv += ["-q"]
    try:
        res["exit"] = int(pytest.main(argv, plugins=[Plugin()]))
    except BaseException as e:
        res["error"] = "".join(traceback.format_exception_only(type(e), e)).strip()
    res["collected"] = collected
    res["tests"] = list(out.values())


# --- without pytest (offline, the first time): functions test_…, classes Test… and unittest.TestCase
def _test_files(ws, args):
    files = []
    wanted = [a.split("::")[0] for a in args]
    for root, dirs, names in os.walk(ws):
        dirs[:] = sorted(d for d in dirs if not d.startswith(".") and d not in ("__pycache__", "node_modules", "venv", ".venv"))
        for n in sorted(names):
            if n.endswith(".py") and (n.startswith("test_") or n.endswith("_test.py")):
                p = _rel(ws, os.path.join(root, n))
                if not wanted or any(p == w or p.startswith(w.rstrip("/") + "/") for w in wanted):
                    files.append(p)
    return files

def _selected(nodeid, args):
    if not args:
        return True
    for a in args:
        if nodeid == a or nodeid.startswith(a + "::") or nodeid.startswith(a.rstrip("/") + "/"):
            return True
    return False

def _with_unittest(ws, args, mode, res):
    import unittest, inspect
    res["engine"] = "unittest (built-in runner: pytest isn't available offline yet)"
    collected, out = [], []
    passed = failed = skipped = 0

    def crash_line(e, path):
        full = os.path.join(ws, path)
        for f in reversed(traceback.extract_tb(e.__traceback__)):
            if f.filename == full:
                return f.lineno, path
        tb = traceback.extract_tb(e.__traceback__)
        return (tb[-1].lineno, _rel(ws, tb[-1].filename)) if tb else (0, "")

    for path in _test_files(ws, args):
        modname = "idle_test_" + path[:-3].replace("/", "_").replace("-", "_").replace(".", "_")
        try:
            spec = importlib.util.spec_from_file_location(modname, os.path.join(ws, path))
            mod = importlib.util.module_from_spec(spec)
            sys.modules[modname] = mod
            spec.loader.exec_module(mod)
        except BaseException as e:
            ln, ef = crash_line(e, path)
            out.append({"id": path, "outcome": "errored", "duration": 0.0, "file": path, "line": 0,
                        "message": "".join(traceback.format_exception_only(type(e), e)).strip(),
                        "details": "".join(traceback.format_exception(type(e), e, e.__traceback__)),
                        "errorLine": ln, "errorFile": ef, "output": ""})
            print("ERROR collecting " + path)
            continue
        items = []
        for name, obj in vars(mod).items():
            if getattr(obj, "__module__", None) != modname:
                continue
            if inspect.isfunction(obj) and name.startswith("test"):
                items.append((path + "::" + name, name, obj.__code__.co_firstlineno, ("func", obj)))
            elif inspect.isclass(obj):
                is_tc = issubclass(obj, unittest.TestCase)
                if not (is_tc or name.startswith("Test")):
                    continue
                for mname, m in vars(obj).items():
                    if mname.startswith("test") and callable(m):
                        line = getattr(getattr(m, "__code__", None), "co_firstlineno", 0)
                        items.append((path + "::" + name + "::" + mname, mname, line, ("tc" if is_tc else "cls", obj, mname)))
        for nodeid, name, line, how in items:
            if not _selected(nodeid, args):
                continue
            collected.append({"id": nodeid, "file": path, "line": line, "name": name})
            if mode == "collect":
                continue
            r = {"id": nodeid, "outcome": "passed", "duration": 0.0, "message": "", "details": "", "file": path,
                 "line": line, "errorLine": 0, "errorFile": "", "output": ""}
            buf = io.StringIO()
            old = (sys.stdout, sys.stderr)
            if mode != "debug":
                sys.stdout = sys.stderr = buf
            t = time.time()
            try:
                if how[0] == "func":
                    how[1]()
                elif how[0] == "cls":
                    inst = how[1]()
                    if hasattr(inst, "setup_method"):
                        inst.setup_method(getattr(inst, how[2]))
                    try:
                        getattr(inst, how[2])()
                    finally:
                        if hasattr(inst, "teardown_method"):
                            inst.teardown_method(getattr(inst, how[2]))
                else:
                    tr = unittest.TestResult()
                    how[1](how[2]).run(tr)
                    if tr.skipped:
                        raise unittest.SkipTest(tr.skipped[0][1])
                    bad = tr.failures + tr.errors
                    if bad and "_DebugStop" in bad[0][1]:
                        r["outcome"] = "skipped"
                        r["message"] = "stopped in the debugger"
                    elif bad:
                        r["outcome"] = "failed" if tr.failures else "errored"
                        r["details"] = bad[0][1]
                        lines = [l for l in bad[0][1].splitlines() if l.strip()]
                        r["message"] = lines[-1].strip() if lines else "failed"
                        for l in bad[0][1].splitlines():
                            l = l.strip()
                            if l.startswith('File "') and path in l and ", line " in l:
                                try:
                                    r["errorLine"] = int(l.split(", line ")[1].split(",")[0])
                                    r["errorFile"] = path
                                except Exception:
                                    pass
            except unittest.SkipTest as e:
                r["outcome"] = "skipped"
                r["message"] = str(e)
            except BaseException as e:
                if type(e).__name__ == "_DebugStop":
                    r["outcome"] = "skipped"
                    r["message"] = "stopped in the debugger"
                    sys.stdout, sys.stderr = old
                    out.append(r)
                    break
                r["outcome"] = "failed"
                r["message"] = "".join(traceback.format_exception_only(type(e), e)).strip()
                r["details"] = "".join(traceback.format_exception(type(e), e, e.__traceback__))
                r["errorLine"], r["errorFile"] = crash_line(e, path)
                if isinstance(e, AssertionError) and not str(e) and r["errorLine"]:
                    # a bare assert: show the line, like pytest does
                    import linecache
                    src = linecache.getline(os.path.join(ws, r["errorFile"]), r["errorLine"]).strip()
                    if src:
                        r["message"] = "AssertionError: " + src
            finally:
                sys.stdout, sys.stderr = old
            r["duration"] = time.time() - t
            r["output"] = buf.getvalue()
            out.append(r)
            mark = {"passed": ".", "failed": "F", "errored": "E", "skipped": "s"}[r["outcome"]]
            if r["outcome"] == "passed": passed += 1
            elif r["outcome"] == "skipped": skipped += 1
            else: failed += 1
            print(mark + " " + nodeid + ("" if r["outcome"] == "passed" else "  " + r["message"].splitlines()[0] if r["message"] else ""))
    if mode != "collect":
        print(str(passed) + " passed, " + str(failed) + " failed, " + str(skipped) + " skipped")
    res["collected"] = collected
    res["tests"] = out
"""#
}
