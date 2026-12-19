// MARK: - The Python that runs the tests (Testing.swift), in the kernel "__tests__" of Pyodide
//
// Generated from tools/test_runner.py (edit that file, then run: python3 tools/test_runner_embed.py).
// It prints pytest's report, then one line "@@IDLE-TESTS@@{json}" with every test (outcome, duration, message,
// traceback, line of the failure, captured output) and what was collected. Without pytest it uses unittest.

extension TestStore {
    static let runner = #"""
import sys, os, json, time, traceback, importlib, importlib.util, io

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
    try:
        import pytest
        have = True
    except Exception:
        have = False
    t0 = time.time()
    if have:
        _with_pytest(pytest, ws, args, mode, res)
    else:
        _with_unittest(ws, args, mode, res)
    res["duration"] = time.time() - t0
    print()
    print("@@IDLE-TESTS@@" + json.dumps(res, ensure_ascii=True))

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

    argv = list(args) + ["-p", "no:cacheprovider", "-p", "no:faulthandler", "--color=no",
                         "--capture=sys", "--continue-on-collection-errors", "-o", "console_output_style=classic", "-rfE"]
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
                    if bad:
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
