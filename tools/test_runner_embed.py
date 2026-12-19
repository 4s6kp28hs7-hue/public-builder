#!/usr/bin/env python3
# Writes idle-pro.swiftpm/TestRunner.swift from tools/test_runner.py (the Python of the Testing view).
# --check: exit 1 if TestRunner.swift is out of date.
import sys, pathlib
here = pathlib.Path(__file__).resolve().parent
src = (here / "test_runner.py").read_text()
assert '"""#' not in src
out = '''// MARK: - The Python that runs the tests (Testing.swift), in the kernel "__tests__" of Pyodide
//
// Generated from tools/test_runner.py (edit that file, then run: python3 tools/test_runner_embed.py).
// It prints pytest's report, then one line "@@IDLE-TESTS@@{json}" with every test (outcome, duration, message,
// traceback, line of the failure, captured output) and what was collected. Without pytest it uses unittest.
// Modes: run, collect, coverage (+ the lines run of the folder's code: coverage.py or a tracer of ours) and
// debug (under the debugger of the app: the results go to /tmp/idle_tests_debug.json, read by TestStore).

extension TestStore {
    static let runner = #"""
''' + src + '''"""#
}
'''
dest = here.parent / "idle-pro.swiftpm" / "TestRunner.swift"
if "--check" in sys.argv:
    ok = dest.exists() and dest.read_text() == out
    print("TestRunner.swift is up to date" if ok else "TestRunner.swift is out of date: run python3 tools/test_runner_embed.py")
    sys.exit(0 if ok else 1)
dest.write_text(out)
print("wrote", dest)
