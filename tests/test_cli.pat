"""patcli tests: registration checks, parsing, conversion, dispatch,
help, exit codes."""

from patcli.cli import Cli, command, opt, arg, Command, parse_line

var last: list[str] = []

enum Mode:
    """A mode.

    fast: fast.
    slow: slow.
    """
    fast
    slow

def show(name: str, count: int, verbose: bool, ratio: float, mode: Mode, tags: list[str], label: Option[str]) -> none:
    """Record the call.

    name: the name.
    count: the count.
    verbose: the flag.
    ratio: a number.
    mode: a choice.
    tags: repeated values.
    label: an optional value.
    """
    last.clear()
    var m = "fast"
    match mode:
        case fast:
            m = "fast"
        case slow:
            m = "slow"
    var t = ",".join(tags)
    var l = label.unwrap_or("-")
    last.append(f"{name}:{count}:{verbose}:{ratio}:{m}:{t}:{l}")

def files(keep: bool, paths: list[str]) -> int:
    """A variadic positional argument; the result is the exit code.

    keep: a flag on by default.
    paths: the files.
    returns: how many.
    """
    last.clear()
    last.append(str(keep) + ":" + "|".join(paths))
    return len(paths)

class Oops:
    """A declared error of the program's own.

    what: what failed.
    """
    what: str

    @trait(Error)
    def message(self) -> str:
        """The message.

        returns: it.
        """
        return "oops: " + self.what

def boom(kind: int) -> none throws ValueError, Oops:
    """Raise.

    kind: 0 a ValueError, else an Oops.
    throws ValueError: kind 0.
    throws Oops: otherwise.
    """
    if kind == 0:
        raise ValueError("kaput")
    raise Oops("the thing")

def make_cli() -> Cli:
    """The test cli.

    returns: it.
    """
    var cli = Cli("demo", "a demo cli")
    cli.add(command("show", show, "show something", [arg("name", "the name"), opt("-n", "--count", "1", "how many"), opt("-v", "--verbose", "", "be verbose"), opt("-r", "--ratio", "0.5", "a ratio"), opt("-m", "--mode", "fast", "the mode"), opt("-t", "--tag", "", "a tag"), opt("", "--label", "", "a label")]))
    cli.add(command("files", files, "count files", [opt("-k", "--keep", "true", "keep them"), arg("paths", "the files")]))
    cli.add(command("boom", boom, "always fails", [arg("kind", "which error", "0")]))
    return cli

def test_method_form():
    """`cli.command(...)` registers what `cli.add(command(...))` does,
    each call reading its own handler's type."""
    var cli = Cli("demo", "a demo cli")
    cli.command("show", show, "show something", [arg("name", "the name"), opt("-n", "--count", "1", "how many"), opt("-v", "--verbose", "", "be verbose"), opt("-r", "--ratio", "0.5", "a ratio"), opt("-m", "--mode", "fast", "the mode"), opt("-t", "--tag", "", "a tag"), opt("", "--label", "", "a label")])
    cli.command("files", files, "count files", [opt("-k", "--keep", "true", "keep them"), arg("paths", "the files")])
    assert len(cli.errors) == 0, "; ".join(cli.errors)
    assert cli.run(["show", "-v", "-n", "3", "bob", "--mode", "slow"]) == 0
    assert last[0] == "bob:3:true:0.5:slow::-", last[0]
    assert cli.run(["files", "a", "b"]) == 2
    assert cli.commands[0].help_text("demo") == make_cli().commands[0].help_text("demo")

def test_dispatch_typed():
    """Options and arguments arrive converted; defaults fill in."""
    var cli = make_cli()
    assert cli.run(["show", "ada"]) == 0
    assert last[0] == "ada:1:false:0.5:fast::-", last[0]
    assert cli.run(["show", "-v", "-n", "3", "bob", "--ratio=2", "--mode", "slow", "-t", "a", "-tb", "--label", "L"]) == 0
    assert last[0] == "bob:3:true:2.0:slow:a,b:L", last[0]

def test_grouped_and_joined_short_options():
    """`-vn5` is -v then -n 5."""
    var cli = make_cli()
    assert cli.run(["show", "-vn5", "x"]) == 0
    assert last[0] == "x:5:true:0.5:fast::-", last[0]

def test_long_names_are_not_short_letters():
    """Bug: the long names' letters were taken as valued short options
    (`--count` made -c, -o, -u, -n and -t valued)."""
    var cli = make_cli()
    assert cli.run(["show", "-v", "x"]) == 0
    assert last[0].starts_with("x:1:true"), last[0]
    assert cli.run(["show", "-c", "x"]) == 2

def test_usage_errors_exit_2():
    """Unknown options and commands, missing and bad values, extra
    arguments are usage errors."""
    var cli = make_cli()
    assert cli.run(["show"]) == 2
    assert cli.run(["show", "x", "-n", "abc"]) == 2
    assert cli.run(["show", "x", "--mode", "medium"]) == 2
    assert cli.run(["show", "x", "--nope"]) == 2
    assert cli.run(["show", "x", "y"]) == 2
    assert cli.run(["show", "x", "-n"]) == 2
    assert cli.run(["show", "x", "--verbose=yes"]) == 2
    assert cli.run(["nope"]) == 2
    assert cli.run([]) == 2

def test_help_exits_0():
    """-h and --help print the help; a value that is "-h" is a value."""
    var cli = make_cli()
    assert cli.run(["--help"]) == 0
    assert cli.run(["show", "--help"]) == 0
    assert cli.run(["show", "--label", "-h", "x"]) == 0
    assert last[0] == "x:1:false:0.5:fast::-h", last[0]

def test_handler_errors_exit_1():
    """A raised exception or a raised class of the program's is exit 1
    (the class's message() read, not its memory as an exception's)."""
    var cli = make_cli()
    assert cli.run(["boom"]) == 1
    assert cli.run(["boom", "1"]) == 1

def test_variadic_negated_flag_and_exit_code():
    """A list positional argument takes the rest; `--no-keep` turns off a
    flag on by default; the handler's int is the exit code; `--` ends the
    options; a negative number is an argument."""
    var cli = make_cli()
    assert cli.run(["files", "a", "b", "-", "c"]) == 4
    assert last[0] == "true:a|b|-|c", last[0]
    assert cli.run(["files", "--no-keep", "--", "-x", "-3"]) == 2
    assert last[0] == "false:-x|-3", last[0]
    assert cli.run(["files", "-7"]) == 1
    assert last[0] == "true:-7", last[0]

def two(a: int, b: int) -> none:
    """Two parameters.

    a: a.
    b: b.
    """
    return

def flag_arg(on: bool) -> none:
    """A bool positional argument (not allowed).

    on: a flag.
    """
    return

def returns_str() -> str:
    """A result that is no exit code.

    returns: text.
    """
    return ""

def test_registration_checks():
    """A command that does not line up with its handler is reported, and
    the cli refuses to run."""
    var cli = Cli("bad")
    cli.add(command("a", two, "", [arg("a", "")]))
    cli.add(command("b", two, "", [arg("a", ""), opt("-b", "", "x", "")]))
    cli.add(command("c", flag_arg, "", [arg("on", "")]))
    cli.add(command("d", returns_str, "", []))
    cli.add(command("e", two, "", [opt("-a", "", "", ""), opt("-a", "", "", "")]))
    assert len(cli.errors) == 5, "; ".join(cli.errors)
    assert cli.errors[0].contains("takes 2 parameter(s)"), cli.errors[0]
    assert cli.errors[1].contains("the default `x`"), cli.errors[1]
    assert cli.errors[2].contains("a bool is an option"), cli.errors[2]
    assert cli.errors[3].contains("returns none or an int"), cli.errors[3]
    assert cli.errors[4].contains("declared twice"), cli.errors[4]
    assert cli.run(["a", "1"]) == 2

def test_help_text():
    """The help shows the forms, the types, the choices and the defaults."""
    var cli = make_cli()
    var h = cli.commands[0].help_text("demo")
    assert h.contains("Usage: demo show [options] <name>"), h
    assert h.contains("-n, --count INT"), h
    assert h.contains("-m, --mode {fast|slow}"), h
    assert h.contains("[default: 0.5]"), h
    assert h.contains("(repeatable)"), h
    var f = cli.commands[1].help_text("demo")
    assert f.contains("Usage: demo files [options] [paths]..."), f
    assert f.contains("--keep / --no-keep"), f
