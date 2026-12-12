import argparse
import os
import re
import subprocess
import sys
from pathlib import Path

TEST_DIR = Path("test")

EXECUTABLE = Path("zig-out") / "bin" / ("zlox.exe" if os.name == "nt" else "zlox")

INTERPRETERS = {
    "zlox": {
        "executable": str(EXECUTABLE),
        "enabled": True,
    },
    "jlox": {
        "executable": None,
        "enabled": False,
    },
    "clox": {
        "executable": None,
        "enabled": False,
    },
}

EXPECTED_OUTPUT = re.compile(r"// expect: ?(.*)")
EXPECTED_ERROR = re.compile(r"// (Error.*)")
ERROR_LINE = re.compile(r"// \[((java|c) )?line (\d+)\] (Error.*)")
EXPECTED_RUNTIME_ERROR = re.compile(r"// expect runtime error: (.+)")
SYNTAX_ERROR = re.compile(r"\[.*line (\d+)\] (Error.+)")
STACK_TRACE = re.compile(r"\[line (\d+)\]")
NON_TEST = re.compile(r"// nontest")

# Test directories that cannot pass against the final interpreter.
SKIP = {
    "test/expressions",
    "test/scanning",
}

passed = 0
failed = 0
skipped = 0
expectations = 0


class Test:
    def __init__(self, path, interpreter):
        self.path = path
        self.interpreter = interpreter

        self.expected_output = []
        self.expected_errors = set()
        self.expected_runtime_error = None
        self.runtime_error_line = 0
        self.expected_exit_code = 0
        self.failures = []

    def parse(self):
        global expectations

        relative = self.path.as_posix()

        if any(relative == skip or relative.startswith(skip + "/") for skip in SKIP):
            return False

        lines = self.path.read_text(encoding="utf-8").splitlines()

        for line_number, line in enumerate(lines, 1):

            if NON_TEST.search(line):
                return False

            match = EXPECTED_OUTPUT.search(line)
            if match:
                self.expected_output.append((line_number, match.group(1)))
                expectations += 1
                continue

            match = ERROR_LINE.search(line)
            if match:
                language = match.group(2)

                if language is None or language == "c":
                    self.expected_errors.add(f"[{match.group(3)}] {match.group(4)}")
                    self.expected_exit_code = 65
                    expectations += 1

                continue

            match = EXPECTED_ERROR.search(line)
            if match:
                self.expected_errors.add(f"[{line_number}] {match.group(1)}")
                self.expected_exit_code = 65
                expectations += 1
                continue

            match = EXPECTED_RUNTIME_ERROR.search(line)
            if match:
                self.expected_runtime_error = match.group(1)
                self.runtime_error_line = line_number
                self.expected_exit_code = 70
                expectations += 1

        if self.expected_errors and self.expected_runtime_error:
            self.fail(f"TEST ERROR: {relative}")
            self.fail("Cannot expect both compile and runtime errors.")
            return False

        return True

    def run(self):
        try:
            result = subprocess.run(
                [self.interpreter, str(self.path)],
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
                timeout=10,
            )

        except subprocess.TimeoutExpired:
            self.fail("Test timed out.")
            return self.failures

        except OSError as error:
            self.fail(f"Could not execute interpreter: {error}")
            return self.failures

        stdout = (result.stdout or "").splitlines()
        stderr = (result.stderr or "").splitlines()

        self.validate_exit_code(result.returncode)
        self.validate_output(stdout)
        self.validate_errors(stderr)

        return self.failures

    def fail(self, message):
        self.failures.append(message)

    def validate_exit_code(self, actual):
        if actual == self.expected_exit_code:
            return

        self.fail(f"Expected exit code {self.expected_exit_code}, got {actual}.")

    def validate_output(self, output):
        if output and output[-1] == "":
            output.pop()

        for index, line in enumerate(output):
            if index >= len(self.expected_output):
                self.fail(f"Unexpected output: {line}")
                continue

            line_number, expected = self.expected_output[index]

            if line != expected:
                self.fail(
                    f"Expected output '{expected}' on line "
                    f"{line_number}, got '{line}'."
                )

        for index in range(len(output), len(self.expected_output)):
            line_number, expected = self.expected_output[index]

            self.fail(
                f"Missing expected output '{expected}' " f"from line {line_number}."
            )

    def validate_errors(self, errors):
        if self.expected_runtime_error is not None:
            self.validate_runtime_error(errors)
        else:
            self.validate_compile_errors(errors)

    def validate_runtime_error(self, errors):
        if not errors:
            self.fail(f"Expected runtime error: {self.expected_runtime_error}")
            return

        if errors[0] != self.expected_runtime_error:
            self.fail(
                f"Expected runtime error '{self.expected_runtime_error}', "
                f"got '{errors[0]}'."
            )

        for line in errors[1:]:
            match = STACK_TRACE.search(line)

            if match:
                actual_line = int(match.group(1))

                if actual_line != self.runtime_error_line:
                    self.fail(
                        f"Expected runtime error on line "
                        f"{self.runtime_error_line}, "
                        f"got line {actual_line}."
                    )
                return

        self.fail("Missing runtime stack trace.")

    def validate_compile_errors(self, errors):
        found = set()
        unexpected = 0

        for line in errors:
            match = SYNTAX_ERROR.search(line)

            if match:
                error = f"[{match.group(1)}] {match.group(2)}"

                if error in self.expected_errors:
                    found.add(error)
                else:
                    self.fail(f"Unexpected error: {line}")
                    unexpected += 1

            elif line.strip():
                self.fail(f"Unexpected stderr: {line}")
                unexpected += 1

            if unexpected >= 10:
                self.fail("Further unexpected errors omitted.")
                break

        for error in self.expected_errors - found:
            self.fail(f"Missing expected error: {error}")


def run_suite(name, path_filter):
    global passed, failed, skipped, expectations

    config = INTERPRETERS[name]
    executable = config["executable"]

    if not config["enabled"] or not executable:
        print(f"Interpreter '{name}' is not configured.")
        return False

    if not Path(executable).exists():
        print(f"Interpreter not found: {executable}")
        return False

    passed = 0
    failed = 0
    skipped = 0
    expectations = 0

    files = sorted(TEST_DIR.rglob("*.lox"))

    files = [path for path in files if "benchmark" not in path.parts]

    # Files outside the filter are not run or counted as skipped.
    if path_filter:
        files = [path for path in files if path.as_posix().startswith(path_filter)]

    results = []

    # Run every test and defer output.
    for path in files:
        test = Test(path, executable)

        if not test.parse():
            skipped += 1
            results.append((path, "SKIP", []))
            continue

        failures = test.run()

        if failures:
            failed += 1
            results.append((path, "FAIL", failures))
        else:
            passed += 1
            results.append((path, "PASS", []))

    # Print only failed tests.
    for path, status, failures in results:
        if status != "FAIL":
            continue

        print(f"FAIL  {path}")

        for failure in failures:
            print(f"      {failure}")

        print()

    # Final summary.
    total = passed + failed + skipped

    print("=" * 45)
    print(f"Interpreter:  {name}")
    print(f"Total:        {total}")
    print(f"Passed:       {passed}")
    print(f"Failed:       {failed}")
    print(f"Skipped:      {skipped}")
    print(f"Expectations: {expectations}")
    print("=" * 45)

    return failed == 0


def main():
    parser = argparse.ArgumentParser(description="Lox interpreter test runner.")

    parser.add_argument(
        "suite",
        nargs="?",
        choices=["zlox", "jlox", "clox", "all"],
        default="zlox",
    )

    parser.add_argument(
        "filter",
        nargs="?",
        default="",
        help="Run only tests whose path starts with this prefix, e.g. test/closure.",
    )

    args = parser.parse_args()

    if not TEST_DIR.exists():
        print(f"Test directory not found: {TEST_DIR}")
        sys.exit(1)

    if args.suite == "all":
        suites = [name for name, config in INTERPRETERS.items() if config["enabled"]]
    else:
        suites = [args.suite]

    success = True

    for name in suites:
        if not run_suite(name, args.filter):
            success = False

    sys.exit(0 if success else 1)


if __name__ == "__main__":
    main()
