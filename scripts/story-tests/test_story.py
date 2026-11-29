"""Unit tests for scripts/story.py, run by scripts/test-story.sh under a coverage gate (AGENTS.md rule 8)."""

import hashlib
import io
import json
import os
import re
import runpy
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from unittest import mock

SCRIPTS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
STORY = os.path.join(SCRIPTS, "story.py")
# The fixture is generated from story.js itself under Node, by the generator in the #173 pull request description; the blob guard below ties it to that file.
STORY_JS = os.path.normpath(os.path.join(SCRIPTS, "..", ".claude", "workflows", "story.js"))
FIXTURE_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures", "story_js_vectors.json")
sys.path.insert(0, SCRIPTS)

import story  # noqa: E402

with open(FIXTURE_PATH, encoding="utf-8") as handle:
    FIXTURE = json.load(handle)

USAGE = "usage: python3 scripts/story.py [--request-file PATH]\n"
HELLO_MARKER = "<!-- story-request: d58b3fa700ef68b8 -->"
REFUSAL_PREFIX = "test_refusal_"


def capture(call):
    """Run call() and return (exit code, stdout, stderr) for the SystemExit it raises."""
    out, err = io.StringIO(), io.StringIO()
    with redirect_stdout(out), redirect_stderr(err):
        try:
            call()
        except SystemExit as exc:
            return exc.code, out.getvalue(), err.getvalue()
    raise AssertionError("expected SystemExit, got a normal return")


class TempCase(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.dir = directory.name

    def request_file(self, data, name="request.txt"):
        path = os.path.join(self.dir, name)
        with open(path, "wb") as handle:
            handle.write(data)
        return path


class StoryTest(TempCase):
    def test_request_file_without_a_path_prints_usage_and_exits_2(self):
        self.assertEqual(capture(lambda: story.main(["--request-file"])), (2, "", USAGE))

    def test_unknown_argument_prints_usage_and_exits_2(self):
        self.assertEqual(capture(lambda: story.main(["nope"])), (2, "", USAGE))

    def test_extra_arguments_print_usage_and_exit_2(self):
        self.assertEqual(capture(lambda: story.main(["--request-file", "a", "b"])), (2, "", USAGE))

    def test_old_python_refuses_with_no_argv(self):
        with mock.patch.object(story.sys, "version_info", (3, 10, 0)):
            self.assertEqual(capture(lambda: story.main([])), (1, "", "error: story.py needs Python 3.11 or later; this is Python 3.10\n"))

    def test_old_python_refuses_before_a_command(self):
        with mock.patch.object(story.sys, "version_info", (3, 10, 0)):
            self.assertEqual(capture(lambda: story.main(["nope"])), (1, "", "error: story.py needs Python 3.11 or later; this is Python 3.10\n"))

    def test_minimum_python_gets_past_the_check(self):
        with mock.patch.object(story.sys, "version_info", (3, 11, 0)):
            self.assertEqual(capture(lambda: story.main(["nope"])), (2, "", USAGE))

    def test_fail_prints_error_and_exits_1(self):
        self.assertEqual(capture(lambda: story.fail("x")), (1, "", "error: x\n"))

    def test_repo_constant(self):
        self.assertEqual(story.REPO, "lioramilbaum/lioramilbaum.github.io")

    def test_main_entry_point_exits_2_with_usage(self):
        with mock.patch.object(sys, "argv", ["story.py", "nope"]):
            code, out, err = capture(lambda: runpy.run_path(STORY, run_name="__main__"))
        self.assertEqual((code, out, err), (2, "", USAGE))

    def test_valid_request_file_prints_its_marker_and_exits_1(self):
        path = self.request_file(b"hello world\n")
        self.assertEqual(
            capture(lambda: story.main(["--request-file", path])),
            (1, "", f"error: the request's marker is {HELLO_MARKER}, but filing is not built yet (#207); no issue was filed\n"),
        )

    def test_valid_stdin_request_prints_its_marker_and_exits_1(self):
        with mock.patch.object(story.sys, "stdin", io.TextIOWrapper(io.BytesIO(b"hello world\n"))):
            self.assertEqual(
                capture(lambda: story.main([])),
                (1, "", f"error: the request's marker is {HELLO_MARKER}, but filing is not built yet (#207); no issue was filed\n"),
            )


class ReadRequestTest(TempCase):
    def test_missing_request_file_is_refused_with_its_reason(self):
        path = os.path.join(self.dir, "missing.txt")
        self.assertEqual(
            capture(lambda: story.main(["--request-file", path])),
            (1, "", f"error: cannot read the request file {path}: No such file or directory; no issue was filed\n"),
        )

    def test_a_directory_is_refused_with_its_reason(self):
        self.assertEqual(
            capture(lambda: story.main(["--request-file", self.dir])),
            (1, "", f"error: cannot read the request file {self.dir}: Is a directory; no issue was filed\n"),
        )

    def test_control_characters_in_the_path_keep_the_error_on_one_line(self):
        for char, escaped in (("\n", "\\n"), ("\r", "\\r"), ("\x1b", "\\x1b"), ("\x7f", "\\x7f"), ("\x85", "\\x85"), ("\u2028", "\\u2028"), ("\u2029", "\\u2029")):
            with self.subTest(char=escaped):
                path = os.path.join(self.dir, "a" + char + "b.txt")
                shown = os.path.join(self.dir, "a" + escaped + "b.txt")
                self.assertEqual(
                    capture(lambda: story.main(["--request-file", path])),
                    (1, "", f"error: cannot read the request file {shown}: No such file or directory; no issue was filed\n"),
                )

    def test_a_non_ascii_path_is_shown_unaltered(self):
        path = os.path.join(self.dir, "caf\u00e9 \u2603.txt")
        self.assertEqual(
            capture(lambda: story.main(["--request-file", path])),
            (1, "", f"error: cannot read the request file {path}: No such file or directory; no issue was filed\n"),
        )

    def test_a_stdin_read_error_is_refused_with_its_reason(self):
        stdin = mock.Mock()
        stdin.buffer.raw.read.side_effect = OSError(5, "Input/output error")
        with mock.patch.object(story.sys, "stdin", stdin):
            self.assertEqual(
                capture(lambda: story.main([])),
                (1, "", "error: cannot read the request from stdin: Input/output error; no issue was filed\n"),
            )

    def test_stdin_is_read_when_no_path_is_given(self):
        with mock.patch.object(story.sys, "stdin", io.TextIOWrapper(io.BytesIO(b"hello world\n"))):
            self.assertEqual(story.read_request(None), "hello world")

    def test_non_utf8_is_refused(self):
        for data in (b"\xff", b"caf\xc3", b"\xed\xa0\x80"):
            with self.subTest(data=data):
                path = self.request_file(data)
                self.assertEqual(
                    capture(lambda: story.main(["--request-file", path])),
                    (1, "", "error: the request is not valid UTF-8; no issue was filed\n"),
                )

    def test_blank_requests_are_refused(self):
        self.assertEqual(len(FIXTURE["blank"]), 6)
        blanks = [b"", b" \t\n", "\ufeff".encode("utf-8")] + [entry["input"].encode("utf-8") for entry in FIXTURE["blank"]]
        for data in blanks:
            with self.subTest(data=data):
                path = self.request_file(data)
                self.assertEqual(
                    capture(lambda: story.main(["--request-file", path])),
                    (1, "", "error: the request is blank; no issue was filed\n"),
                )

    def test_python_only_whitespace_is_not_refused(self):
        path = self.request_file("\x1c\x1d\x1e\x1f\x85".encode("utf-8"))
        self.assertEqual(story.read_request(path), "\x1c\x1d\x1e\x1f\x85")

    def test_request_vectors_trim_and_mark_as_story_js_does(self):
        inputs = [vector["input"] for vector in FIXTURE["requests"]]
        self.assertEqual(len(inputs), 11)
        self.assertIn("\ufeffhello world\u00a0", inputs)
        self.assertIn("\u00a0nbsp\u00a0 vector\u00a0", inputs)
        for vector in FIXTURE["requests"]:
            with self.subTest(input=vector["input"]):
                path = self.request_file(vector["input"].encode("utf-8"))
                request = story.read_request(path)
                self.assertEqual(request, vector["trimmed"])
                self.assertEqual(story.request_marker(request), vector["marker"])

    def test_bom_request_gets_its_full_error_line(self):
        path = self.request_file("\ufeffhello world\u00a0".encode("utf-8"))
        self.assertEqual(
            capture(lambda: story.main(["--request-file", path])),
            (1, "", f"error: the request's marker is {HELLO_MARKER}, but filing is not built yet (#207); no issue was filed\n"),
        )

    def test_stub_claude_is_never_called_on_a_refusal(self):
        with tempfile.TemporaryDirectory() as bindir:
            log = os.path.join(bindir, "calls.log")
            stub = os.path.join(bindir, "claude")
            with open(stub, "w", encoding="utf-8") as handle:
                handle.write(f'#!/bin/sh\necho called >> "{log}"\n')
            os.chmod(stub, 0o755)
            env = dict(os.environ, PATH=bindir + os.pathsep + os.environ.get("PATH", ""))
            result = subprocess.run([sys.executable, "-I", STORY], input=b" \t\n", capture_output=True, env=env, check=False, timeout=30)
            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stdout, b"")
            self.assertEqual(result.stderr, b"error: the request is blank; no issue was filed\n")
            self.assertFalse(os.path.exists(log))


class StdinTest(TempCase):
    def setUp(self):
        super().setUp()
        self.bindir = os.path.join(self.dir, "bin")
        os.mkdir(self.bindir)
        self.log = os.path.join(self.dir, "calls.log")
        stub = os.path.join(self.bindir, "claude")
        with open(stub, "w", encoding="utf-8") as handle:
            handle.write(f'#!/bin/sh\necho called >> "{self.log}"\n')
        os.chmod(stub, 0o755)
        self.env = dict(os.environ, PATH=self.bindir + os.pathsep + os.environ.get("PATH", ""))

    def test_closed_stdin_is_refused_with_its_reason(self):
        with mock.patch.object(story.sys, "stdin", None):
            self.assertEqual(
                capture(lambda: story.main([])),
                (1, "", "error: cannot read the request from stdin: Bad file descriptor; no issue was filed\n"),
            )

    def test_non_blocking_empty_stdin_is_refused_with_its_reason(self):
        stdin = mock.Mock()
        stdin.buffer.raw.read.return_value = None
        with mock.patch.object(story.sys, "stdin", stdin):
            self.assertEqual(
                capture(lambda: story.main([])),
                (1, "", "error: cannot read the request from stdin: Resource temporarily unavailable; no issue was filed\n"),
            )

    def test_partial_non_blocking_stdin_is_refused_with_its_reason(self):
        stdin = mock.Mock()
        stdin.buffer.raw.read.side_effect = [b"hello ", None]
        with mock.patch.object(story.sys, "stdin", stdin):
            self.assertEqual(
                capture(lambda: story.main([])),
                (1, "", "error: cannot read the request from stdin: Resource temporarily unavailable; no issue was filed\n"),
            )

    def test_stdin_chunks_are_joined_until_eof(self):
        stdin = mock.Mock()
        stdin.buffer.raw.read.side_effect = [b"hello", b" world\n", b""]
        with mock.patch.object(story.sys, "stdin", stdin):
            self.assertEqual(story.read_request(None), "hello world")

    def test_closed_stdin_in_a_real_process_is_refused(self):
        command = f'exec "{sys.executable}" -I "{STORY}" <&-'
        result = subprocess.run(["/bin/sh", "-c", command], capture_output=True, env=self.env, check=False, timeout=30)
        self.assertEqual(
            (result.returncode, result.stdout, result.stderr),
            (1, b"", b"error: cannot read the request from stdin: Bad file descriptor; no issue was filed\n"),
        )
        self.assertFalse(os.path.exists(self.log))

    def test_non_blocking_empty_stdin_in_a_real_process_is_refused(self):
        read_end, write_end = os.pipe()
        self.addCleanup(os.close, read_end)
        self.addCleanup(os.close, write_end)
        os.set_blocking(read_end, False)
        result = subprocess.run([sys.executable, "-I", STORY], stdin=read_end, capture_output=True, env=self.env, check=False, timeout=30)
        self.assertEqual(
            (result.returncode, result.stdout, result.stderr),
            (1, b"", b"error: cannot read the request from stdin: Resource temporarily unavailable; no issue was filed\n"),
        )
        self.assertFalse(os.path.exists(self.log))

    def test_partial_non_blocking_stdin_in_a_real_process_is_refused(self):
        # The write end stays open, so the child reads "hello " and then gets EAGAIN, not EOF.
        read_end, write_end = os.pipe()
        self.addCleanup(os.close, read_end)
        self.addCleanup(os.close, write_end)
        os.write(write_end, b"hello ")
        os.set_blocking(read_end, False)
        result = subprocess.run([sys.executable, "-I", STORY], stdin=read_end, capture_output=True, env=self.env, check=False, timeout=30)
        self.assertEqual(
            (result.returncode, result.stdout, result.stderr),
            (1, b"", b"error: cannot read the request from stdin: Resource temporarily unavailable; no issue was filed\n"),
        )
        self.assertFalse(os.path.exists(self.log))

    def test_blocking_stdin_written_in_two_parts_is_read_whole(self):
        # However the pipe splits the two writes, the child reads to EOF, so the marker is the one for "hello world".
        command = [sys.executable, "-I", STORY]
        with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=self.env) as proc:
            proc.stdin.write(b"hello ")
            proc.stdin.flush()
            try:
                out, err = proc.communicate(b"world\n", timeout=30)
            finally:
                proc.kill()
        self.assertEqual(
            (proc.returncode, out, err),
            (1, b"", f"error: the request's marker is {HELLO_MARKER}, but filing is not built yet (#207); no issue was filed\n".encode("utf-8")),
        )
        self.assertFalse(os.path.exists(self.log))


class IntentTest(TempCase):
    def test_fixture_has_34_refusal_cases(self):
        # A guard: an empty or shortened fixture list fails here, and the generated methods below are counted against it.
        self.assertEqual(len(FIXTURE["refusals"]), 34)
        generated = [name for name in vars(IntentTest) if name.startswith(REFUSAL_PREFIX)]
        self.assertEqual(len(generated), len(FIXTURE["refusals"]))

    def test_bodies_match_story_js(self):
        self.assertEqual(len(FIXTURE["bodies"]), 5)
        for case in FIXTURE["bodies"]:
            with self.subTest(request=case["request"]):
                path = self.request_file(case["request"].encode("utf-8"))
                marker = story.request_marker(story.read_request(path))
                title, intent = story.check_intent(case["intent"])
                self.assertEqual(title, case["title"])
                self.assertEqual(story.issue_body(intent, marker), case["body"])

    def test_titles_at_the_limit_pass(self):
        self.assertEqual(story.title_line("b" * 80), "b" * 80)
        self.assertEqual(story.title_line("\U0001F600" * 41), "\U0001F600" * 41)

    def test_text_refuses_non_strings(self):
        self.assertEqual(story.text(None), "")
        self.assertEqual(story.text(["x"]), "")

    def test_text_collapses_js_whitespace_only(self):
        self.assertEqual(story.text(" a \u00a0\t b\n "), "a b")
        self.assertEqual(story.text("a\x85b\x1c"), "a\x85b\x1c")

    def test_js_whitespace_matches_the_javascript_set(self):
        self.assertEqual(len(FIXTURE["whitespace"]), 25)
        self.assertEqual(len(story.JS_WHITESPACE), len(FIXTURE["whitespace"]))
        self.assertEqual({ord(c) for c in story.JS_WHITESPACE}, set(FIXTURE["whitespace"]))


def refusal_test(case):
    # The factory gives each method its own case; a loop variable would leave every method on the last case.
    def test(self):
        with self.assertRaises(story.StoryError) as raised:
            story.check_intent(case["intent"])
        self.assertEqual(str(raised.exception), case["message"])

    test.__doc__ = case["name"]
    return test


# One test method per refusal case, so a failure names the case. A name collision would drop a case, so it stops the import.
for case in FIXTURE["refusals"]:
    method = REFUSAL_PREFIX + re.sub(r"[^A-Za-z0-9]+", "_", case["name"]).strip("_")
    if hasattr(IntentTest, method):
        raise RuntimeError(f"refusal fixture cases collide on the test name {method!r} ({case['name']!r})")
    setattr(IntentTest, method, refusal_test(case))


def fake(prefix, count, alphabet="A1"):
    # Built at run time so that no token-shaped string or key header is written out in this file.
    return prefix + (alphabet * count)[:count]


def header(*words):
    return "-----BEGIN" + "".join(" " + word for word in words) + " PRIVATE KEY-----"


class SecretScanTest(unittest.TestCase):
    REFUSED = "find_secret: values must be a list, tuple, set or frozenset of strings"

    def assertFound(self, text, name, values=(), token=None):
        result = story.find_secret(text, values)
        self.assertEqual(result, name)
        if token is not None:
            self.assertNotIn(token, result)

    def test_each_gh_prefix_is_found_inside_text(self):
        for letter in "pousr":
            with self.subTest(letter=letter):
                token = fake("gh" + letter + "_", 36, "aZ9")
                self.assertFound("see " + token + " here", story.SECRET_PATTERNS[0][0], token=token)

    def test_github_pat_is_found_inside_text(self):
        token = fake("github_pat_", 22, "aZ_9")
        self.assertFound("x " + token + " y", story.SECRET_PATTERNS[1][0], token=token)

    def test_anthropic_key_with_dash_and_underscore_is_found(self):
        token = fake("sk-ant-", 20, "aZ-_9")
        self.assertFound("x " + token + " y", story.SECRET_PATTERNS[2][0], token=token)

    def test_aws_key_ids_are_found(self):
        for prefix in ("AKIA", "ASIA"):
            with self.subTest(prefix=prefix):
                token = fake(prefix, 16, "AZ09")
                self.assertFound("key " + token, story.SECRET_PATTERNS[3][0], token=token)

    def test_private_key_headers_are_found(self):
        for words in ((), ("RSA",), ("OPENSSH",), ("ENCRYPTED",), ("EC",), ("SSH2", "ENCRYPTED")):
            with self.subTest(words=words):
                text = "before\n" + header(*words) + "\nbody"
                self.assertFound(text, story.SECRET_PATTERNS[4][0])

    def test_a_longer_token_is_found(self):
        token = fake("gh" + "p_", 37)
        self.assertFound(token, story.SECRET_PATTERNS[0][0], token=token)

    def test_one_character_short_is_not_found(self):
        cases = (
            ("gh" + "p_", 35, "AB9"),
            ("github_pat_", 21, "AB9_"),
            ("sk-ant-", 19, "AB9-_"),
            ("AKIA", 15, "AB9"),
        )
        for prefix, count, alphabet in cases:
            short = fake(prefix, count, alphabet)
            for text in (short + " ", short):
                with self.subTest(text=text):
                    self.assertIsNone(story.find_secret(text))

    def test_near_misses_are_not_found(self):
        near = (
            fake("gh" + "x_", 36),
            fake("AKIA", 15, "AB9") + "p",
            "-----BEGIN" + " PUBLIC" + " KEY-----",
            "-----BEGIN" + " CERTIFICATE" + "-----",
            "-----BEGIN" + " RSA" + " PRIVATE KEY" + "----",
        )
        for text in near:
            with self.subTest(text=text):
                self.assertIsNone(story.find_secret(text))

    def test_hex_digests_are_not_found(self):
        sha = "0123456789abcdef" * 2 + "01234567"
        digest = "0123456789abcdef" * 4
        for value in (sha, sha.upper(), digest, digest.upper()):
            with self.subTest(value=value):
                self.assertIsNone(story.find_secret(value))
                self.assertIsNone(story.find_secret(value, ["unrelated value"]))

    def test_a_passed_value_is_found(self):
        text = "the value is XYZ-123 here"
        self.assertFound(text, story.SECRET_VALUE, values=["XYZ-123"], token="XYZ-123")

    def test_the_same_text_without_values_is_not_found(self):
        self.assertIsNone(story.find_secret("the value is XYZ-123 here", ()))

    def test_the_second_value_is_found(self):
        self.assertFound("alpha beta", story.SECRET_VALUE, values=["zzz", "beta"], token="beta")

    def test_a_pattern_beside_a_value_gives_the_pattern(self):
        token = fake("gh" + "p_", 36, "aZ9")
        self.assertFound(token + " XYZ-123", story.SECRET_PATTERNS[0][0], values=["XYZ-123"], token=token)

    def test_patterns_are_reported_in_list_order(self):
        token = fake("gh" + "p_", 36, "aZ9")
        other = fake("sk-ant-", 20, "aZ-_9")
        self.assertFound(other + " " + token, story.SECRET_PATTERNS[0][0], token=token)

    def test_values_are_matched_case_sensitively(self):
        self.assertIsNone(story.find_secret("the value is xyz-123 here", ["XYZ-123"]))

    def test_each_token_is_found_with_alphanumerics_around_it(self):
        cases = (
            ("gh" + "p_", 36, "aZ9", 0),
            ("github_pat_", 22, "aZ_9", 1),
            ("github_pat_", 23, "aZ_9", 1),
            ("sk-ant-", 20, "aZ-_9", 2),
            ("sk-ant-", 21, "aZ-_9", 2),
            ("AKIA", 16, "AZ09", 3),
            ("ASIA", 16, "AZ09", 3),
        )
        for prefix, count, alphabet, index in cases:
            with self.subTest(prefix=prefix, count=count):
                token = fake(prefix, count, alphabet)
                self.assertFound("a" + token + "9", story.SECRET_PATTERNS[index][0], token=token)

    def test_a_private_key_header_is_found_with_alphanumerics_after_it(self):
        self.assertFound("a" + header("RSA") + "9", story.SECRET_PATTERNS[4][0], token=header("RSA"))

    def assertRefused(self, text, values):
        with self.assertRaises(TypeError) as raised:
            story.find_secret(text, values)
        self.assertEqual(str(raised.exception), self.REFUSED)
        return str(raised.exception)

    def test_a_bare_empty_string_is_refused(self):
        self.assertRefused("clean text", "")

    def test_a_bare_non_empty_string_is_refused_and_its_value_is_not_in_the_message(self):
        message = self.assertRefused("the value is XYZ-123 here", "XYZ-123")
        self.assertNotIn("XYZ-123", message)

    def test_a_bare_string_is_refused_even_when_the_text_holds_a_token(self):
        token = fake("gh" + "p_", 36, "aZ9")
        message = self.assertRefused(token, "XYZ-123")
        self.assertNotIn(token, message)

    def test_a_generator_is_refused(self):
        self.assertRefused("the value is XYZ-123 here", (value for value in ["XYZ-123"]))

    def test_bytes_and_bytearray_are_refused(self):
        self.assertRefused("clean text", b"")
        self.assertRefused("clean text", bytearray())
        self.assertRefused("the value is XYZ-123 here", b"XYZ-123")

    def test_a_dict_and_its_values_view_are_refused(self):
        self.assertRefused("the value is XYZ-123 here", {"XYZ-123": 1})
        self.assertRefused("the value is XYZ-123 here", {"name": "XYZ-123"}.values())

    def test_lists_tuples_sets_and_frozensets_are_accepted(self):
        for values in (["XYZ-123"], ("XYZ-123",), {"XYZ-123"}, frozenset({"XYZ-123"})):
            with self.subTest(type=type(values).__name__):
                self.assertEqual(story.find_secret("the value is XYZ-123 here", values), story.SECRET_VALUE)

    def test_an_empty_value_is_refused(self):
        self.assertEqual(story.find_secret("anything", [""]), story.SECRET_VALUE)
        self.assertEqual(story.find_secret("", [""]), story.SECRET_VALUE)

    def test_patterns_are_listed_in_order(self):
        self.assertEqual(
            [name for name, _ in story.SECRET_PATTERNS],
            [
                "a GitHub token (gh[pousr]_)",
                "a GitHub fine-grained token (github_pat_)",
                "an Anthropic key (sk-ant-)",
                "an AWS access key ID (AKIA or ASIA)",
                "a private-key header",
            ],
        )


class ReasonFilterTest(unittest.TestCase):
    WITHHELD = "the reason was withheld because it may hold a secret"
    EMPTY = "the reason has no printable text"
    SHA = "0123456789abcdef" * 2 + "01234567"

    def test_each_secret_pattern_is_withheld(self):
        # Keyed by pattern index, so a pattern with no sample, or a sample that is not that pattern, fails here.
        samples = {
            0: [fake("gh" + letter + "_", 36, "aZ9") for letter in "pousr"],
            1: [fake("github_pat_", 22, "aZ_9")],
            2: [fake("sk-ant-", 20, "aZ-_9")],
            3: [fake(prefix, 16, "AZ09") for prefix in ("AKIA", "ASIA")],
            4: [header("RSA")],
        }
        self.assertEqual(sorted(samples), list(range(len(story.SECRET_PATTERNS))))
        for index, texts in samples.items():
            for text in texts:
                with self.subTest(pattern=story.SECRET_PATTERNS[index][0], text=text[:8]):
                    self.assertEqual(story.find_secret(text), story.SECRET_PATTERNS[index][0])
                    self.assertEqual(story.filter_reason("before " + text + " after"), self.WITHHELD)
                    self.assertEqual(story.filter_reason(text), self.WITHHELD)

    def test_a_key_run_is_withheld(self):
        run = fake("", 40, "Ab/+")
        self.assertEqual(story.filter_reason("before " + run + " after"), self.WITHHELD)

    def test_a_key_run_next_to_punctuation_is_withheld(self):
        run = fake("", 40, "Ab/+")
        for text in ("key=" + run, "token:" + run, "'" + run + "'", "(" + run + ")", run + ".", run + "=="):
            with self.subTest(text=text[:6]):
                self.assertEqual(story.filter_reason(text), self.WITHHELD)

    def test_a_sha_and_a_39_character_run_are_kept(self):
        run = fake("", 39, "Ab/+")
        self.assertEqual(story.filter_reason(self.SHA), self.SHA)
        self.assertEqual(story.filter_reason("see " + self.SHA), "see " + self.SHA)
        self.assertEqual(story.filter_reason(run), run)

    def test_a_reason_over_200_characters_is_cut_to_200(self):
        text = "word " * 39 + "wordxy"
        self.assertEqual(len(text), 201)
        self.assertEqual(story.filter_reason(text), text[:200])

    def test_a_reason_of_exactly_200_characters_is_unchanged(self):
        text = "word " * 39 + "wordx"
        self.assertEqual(len(text), 200)
        self.assertEqual(story.filter_reason(text), text)

    def test_a_cut_that_lands_on_a_space_keeps_that_space(self):
        # The cut comes after the trim, so the 200th character is kept even when it is a space.
        text = "x" * 39 + (" " + "y" * 39) * 4 + " z"
        self.assertEqual(len(text), 201)
        self.assertEqual(text[199], " ")
        self.assertEqual(story.filter_reason(text), text[:200])
        self.assertEqual(story.filter_reason(text)[-1], " ")

    def test_key_runs_that_are_not_a_lowercase_sha_are_withheld(self):
        cases = (
            fake("", 40, "Ab/+"),
            fake("", 40, "0123456789abcdef+/"),
            self.SHA + "0",
            "0123456789abcdef" * 4,
            self.SHA.upper(),
            "commit/" + self.SHA,
        )
        for text in cases:
            with self.subTest(text=text):
                self.assertEqual(story.filter_reason(text), self.WITHHELD)

    def test_a_key_run_with_a_dash_or_underscore_is_withheld(self):
        for text in (fake("", 40, "Ab-"), fake("", 40, "Ab_")):
            with self.subTest(text=text[:4]):
                self.assertIn(text[2], "-_")
                self.assertEqual(story.filter_reason(text), self.WITHHELD)

    def test_every_printable_character_counts_toward_a_run_and_a_sha_as_listed(self):
        for code in range(0x21, 0x7F):
            char = chr(code)
            key = char.isalnum() or char in "+/_-"
            for base, kept in (("z", not key), ("0", not key or char in "0123456789abcdef")):
                text = base * 39 + char
                with self.subTest(base=base, char=char):
                    self.assertEqual(story.filter_reason(text), text if kept else self.WITHHELD)

    def test_every_key_run_is_checked_not_only_the_first_or_the_last(self):
        run = fake("", 40, "Ab/+")
        cases = (
            self.SHA + " " + run,
            run + " " + self.SHA,
            self.SHA + " " + run + " " + self.SHA,
        )
        for text in cases:
            with self.subTest(text=text[:8]):
                self.assertEqual(story.filter_reason(text), self.WITHHELD)

    def test_the_exact_output_drops_a_non_ascii_letter_and_collapses_whitespace(self):
        self.assertEqual(story.filter_reason("café\tau\n\n lait"), "caf au lait")

    def test_control_and_invisible_characters_are_dropped(self):
        self.assertEqual(story.filter_reason("a\x00b\x07c\x7fd\x85e\u200bf"), "abcdef")
        self.assertEqual(story.filter_reason("a\xa0b"), "ab")

    def test_characters_above_u00ff_are_dropped(self):
        self.assertEqual(story.filter_reason("a\u0100\u00a0\u2003\u202e\u3000\ufeff\U0001f511b"), "ab")

    def test_a_dropped_character_between_spaces_leaves_one_space(self):
        self.assertEqual(story.filter_reason("a é b"), "a b")

    def test_every_character_is_joined_kept_or_dropped_as_the_allow_list_says(self):
        for code in range(256):
            char = chr(code)
            with self.subTest(code=code):
                if char in "\t\n\x0b\x0c\r ":
                    expected = "a b"
                elif 0x21 <= code <= 0x7e:
                    expected = "a" + char + "b"
                else:
                    expected = "ab"
                self.assertEqual(story.filter_reason("a" + char + "b"), expected)

    def test_a_pattern_split_by_a_dropped_character_is_withheld(self):
        token = fake("gh" + "p_", 36, "aZ9")
        self.assertEqual(story.filter_reason(token[:10] + "é" + token[10:]), self.WITHHELD)
        self.assertEqual(story.filter_reason(token[:10] + "\x00" + token[10:]), self.WITHHELD)

    def test_a_token_past_position_190_is_withheld_before_the_cut(self):
        token = fake("gh" + "p_", 36, "aZ9")
        text = "x " * 95 + token + " y" * 15
        self.assertEqual(len(text), 260)
        self.assertEqual(story.filter_reason(text), self.WITHHELD)

    def test_a_short_token_split_by_a_dropped_character_is_withheld(self):
        # Shorter than 40 characters, so KEY_RUN does not withhold it: only the pattern check can.
        token = fake("AKIA", 16, "AZ09")
        for dropped in ("é", "\x00", "\xa0"):
            with self.subTest(dropped=dropped):
                self.assertEqual(story.filter_reason(token[:10] + dropped + token[10:]), self.WITHHELD)

    def test_a_short_token_straddling_position_200_is_withheld_before_the_cut(self):
        token = fake("AKIA", 16, "AZ09")
        text = "x " * 95 + token + " y" * 15
        self.assertLess(text.index(token), 200)
        self.assertGreater(text.index(token) + len(token), 200)
        self.assertEqual(story.filter_reason(text), self.WITHHELD)

    def test_a_key_run_straddling_position_200_is_withheld_before_the_cut(self):
        run = fake("", 40, "Ab/+")
        text = "x " * 90 + run + " y"
        self.assertEqual(story.filter_reason(text), self.WITHHELD)

    def test_a_token_behind_many_dropped_characters_is_withheld_before_the_cut(self):
        # A cut of the raw reason before cleaning (for example reason[:300]) would remove the token, so the check must run on the whole reason.
        self.assertEqual(story.filter_reason("é" * 1000 + fake("AKIA", 16, "AZ09")), self.WITHHELD)

    def test_a_sha_followed_by_a_dropped_character_and_letters_is_withheld(self):
        self.assertEqual(story.filter_reason(self.SHA + "é" + "abc"), self.WITHHELD)

    def test_a_private_key_header_with_a_newline_between_words_is_withheld(self):
        text = "before " + header("RSA").replace("BEGIN RSA", "BEGIN\nRSA")
        self.assertEqual(story.filter_reason(text), self.WITHHELD)

    def test_empty_results_say_there_is_no_printable_text(self):
        for text in ("", " \t\n", "éé"):
            with self.subTest(text=text):
                self.assertEqual(story.filter_reason(text), self.EMPTY)

    def test_a_non_string_is_refused_with_a_fixed_message(self):
        for value in (None, b"XYZ-123", 1):
            with self.subTest(type=type(value).__name__):
                with self.assertRaises(TypeError) as raised:
                    story.filter_reason(value)
                self.assertEqual(str(raised.exception), "filter_reason: reason must be a string")

    def test_the_text_is_trimmed(self):
        self.assertEqual(story.filter_reason(" a "), "a")


class StoryJsGuardTest(unittest.TestCase):
    def test_fixture_was_generated_from_this_story_js(self):
        with open(STORY_JS, "rb") as handle:
            data = handle.read()
        blob = hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()
        self.assertEqual(
            blob,
            FIXTURE["source"]["blob"],
            "story.js changed since the fixture was generated: port the change to scripts/story.py, then regenerate the fixture with the generator in the #173 pull request description; never edit the blob hash by hand",
        )
