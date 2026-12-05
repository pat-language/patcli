# names: Cli Command CommandSpec Spec command opt arg
"""patcli: a typer-like command line for pat.

A command is a handler and the command-line names of its parameters, in
the handler's order; the types come from the handler itself (pat's
`type_desc`), so a parameter is declared by its name, its default and
its help:

```pat
def greet(name: str, times: int, loud: bool, tags: list[str]) -> int:
    ...

var cli = Cli("demo", "a demo")
cli.add(command("greet", greet, "greet someone", [
    arg("name", "who to greet"),
    opt("-n", "--times", "1", "how many times"),
    opt("-l", "--loud", "", "shout"),
    opt("-t", "--tag", "", "a tag (repeat it)"),
]))

def main() -> int:
    return cli.run(argv())
```

A parameter's type gives its form: `bool` is a flag (`--loud`, and
`--no-loud` when its default is true), `int`, `float`, `str`, `char`
and enums of unit variants take a value, `Option[T]` may be left out
(none), `list[T]` repeats (an option given several times, or the last
positional argument taking the rest). The command line is read as
glibc's getopt reads it: options anywhere, `-n5` or `-n 5`, grouped
flags `-lv`, `--times=5` or `--times 5`, `--` ends the options, `-`
alone is an argument; a token starting with '-' that is no declared
option but a number (`-3`, `-0.5`) is an argument.

`run` returns the exit code: 0, or the handler's `int` result; 1 when
the handler raised (`error: <Type>: <message>` on stderr); 2 for a usage
error (the message and the usage line). `-h` / `--help` prints the help.
A command whose parameters do not line up with its handler is reported
when it is registered and makes `run` exit 2. Compiled modes only (the
handler is called dynamically, through patdyn).
"""

from std.json import Json, JsonNull, JsonBool, JsonInt, JsonFloat, JsonStr, JsonArray
from patdyn.types import TType, TypeSet, parse_type_desc
from patdyn.typed import FieldError, decode_json, call_typed, release_box, loc_of
from patdyn.dyn import fn_addr, value_tag, value_payload

@clone
class Spec:
    """One parameter as the command line spells it.

    short: the short form ("-n"; "" for none).
    long: the long form ("--times"; "" for none: a positional argument
        has neither).
    name: the name in help and errors (the long form without dashes, or
        the argument's name).
    default: the default's text ("" for none: then required, unless the
        type is a bool, an Option or a list).
    help: the one-line help.
    positional: whether it is a positional argument.
    """
    short: str
    long: str
    name: str
    default: str
    help: str
    positional: bool

def opt(short: str, long: str, default: str, help: str) -> Spec:
    """An option.

    short: its short form, "-n" (or "" for none).
    long: its long form, "--times" (or "" for none).
    default: its default's text ("" for none).
    help: its help line.
    returns: the parameter.
    """
    var s = short if short == "" or short.starts_with("-") else "-" + short
    var l = long if long == "" or long.starts_with("--") else "--" + long
    var name = l.byte_slice(2, l.byte_len()) if l != "" else s.byte_slice(1, s.byte_len())
    return Spec(s, l, name, default, help, false)

def arg(name: str, help: str, default: str = "") -> Spec:
    """A positional argument.

    name: its name.
    help: its help line.
    default: its default's text ("" for none).
    returns: the parameter.
    """
    return Spec("", "", name, default, help, true)

class CommandSpec:
    """A command to register (made by `command`).

    name: the subcommand word.
    desc: the handler's `type_desc`.
    handler: the handler's box address.
    help: the one-line summary.
    params: the parameters, in the handler's order.
    """
    name: str
    desc: str
    handler: int
    help: str
    params: list[Spec]

def command[H](name: str, handler: H, help: str, params: list[Spec]) -> CommandSpec:
    """A command: its word, its handler and its parameters in the
    handler's order.

    name: the subcommand word.
    handler: the handler function.
    help: the one-line summary.
    params: the parameters (`opt`, `arg`), in the handler's order.
    returns: the command, for `Cli.add`.
    """
    return CommandSpec(name, type_desc(handler), fn_addr(handler), help, params.clone())

class Command:
    """A registered command.

    name: the subcommand word.
    handler: the handler's box address.
    help: the one-line summary.
    params: the parameters, in the handler's order.
    types: the parameters' types, in the same order.
    returns: the handler's result type.
    ts: the classes and enums the types reach.
    """
    name: str
    handler: int
    help: str
    params: list[Spec]
    types: list[TType]
    returns: TType
    ts: TypeSet

    def usage_line(self, prog: str) -> str:
        """The command's usage line.

        prog: the program name.
        returns: `prog name [options] <args...>`.
        """
        var out = prog + " " + self.name
        var has_opt = false
        for p in self.params:
            if not p.positional:
                has_opt = true
        if has_opt:
            out += " [options]"
        for i in range(len(self.params)):
            var p = self.params[i]
            if p.positional:
                var t = self.types[i]
                var dots = "..." if t.kind == "list" else ""
                if p.default == "" and t.kind != "option" and t.kind != "list":
                    out += " <" + p.name + ">" + dots
                else:
                    out += " [" + p.name + "]" + dots
        return out

    def help_text(self, prog: str) -> str:
        """The command's full help.

        prog: the program name.
        returns: the summary, the usage, the options, the arguments.
        """
        var out = self.help + "\n\nUsage: " + self.usage_line(prog) + "\n"
        var opts: list[(str, str)] = []
        var args: list[(str, str)] = []
        for i in range(len(self.params)):
            var p = self.params[i]
            var t = self.types[i]
            var detail = p.help
            if p.default != "" and t.kind != "bool":
                detail += " [default: " + p.default + "]"
            if p.positional:
                args.append(("<" + p.name + "> " + metavar(t, self.ts), detail))
            else:
                var forms = p.short
                if p.long != "":
                    if forms != "":
                        forms += ", "
                    forms += p.long
                    if t.kind == "bool" and p.default == "true":
                        forms += " / --no-" + p.long.byte_slice(2, p.long.byte_len())
                if t.kind != "bool":
                    forms += " " + metavar(t, self.ts)
                if t.kind == "list":
                    detail += " (repeatable)"
                opts.append((forms, detail))
        opts.append(("-h, --help", "show this help"))
        out += "\nOptions:\n" + columns(opts)
        if len(args) > 0:
            out += "\nArguments:\n" + columns(args)
        return out

def metavar(t: TType, ts: TypeSet) -> str:
    """How help shows a value of a type.

    t: the type.
    ts: the classes and enums.
    returns: INT, FLOAT, TEXT, CHAR, a choice `{a|b}`, ...
    """
    var inner = t.args[0] if t.kind == "option" or t.kind == "list" else t
    match inner.kind:
        case "int":
            return "INT"
        case "float":
            return "FLOAT"
        case "char":
            return "CHAR"
        case "enum":
            match ts.enums.get(inner.name):
                case Some(e):
                    var names: list[str] = []
                    for v in e.variants:
                        names.append(v[0])
                    return "{" + "|".join(names) + "}"
                case None:
                    return "TEXT"
        case _:
            return "TEXT"

def columns(rows: list[(str, str)]) -> str:
    """Two aligned columns, indented.

    rows: (left, right) per line.
    returns: the lines.
    """
    var w = 0
    for r in rows:
        w = max(w, len(r[0]))
    var out = ""
    for r in rows:
        out += "  " + r[0] + "".join([" " for i in range(w - len(r[0]) + 3)]) + r[1] + "\n"
    return out

def value_ok(t: TType, ts: TypeSet) -> bool:
    """Whether a command-line text can hold a value of t.

    t: the type.
    ts: the classes and enums.
    returns: it.
    """
    match t.kind:
        case "int":
            return true
        case "float":
            return true
        case "bool":
            return true
        case "str":
            return true
        case "char":
            return true
        case "enum":
            match ts.enums.get(t.name):
                case Some(e):
                    for v in e.variants:
                        if len(v[1]) > 0:
                            return false
                    return true
                case None:
                    return false
        case _:
            return false

def text_json(t: TType, raw: str) -> Json:
    """A command-line text as the JSON its type reads (text that does
    not parse stays a string: the decoding names the problem).

    t: the type.
    raw: the text.
    returns: the value.
    """
    match t.kind:
        case "int":
            match raw.trim().parse_int():
                case Some(i):
                    return JsonInt(i)
                case None:
                    return JsonStr(raw)
        case "float":
            match raw.trim().parse_float():
                case Some(f):
                    return JsonFloat(f)
                case None:
                    return JsonStr(raw)
        case "bool":
            var l = raw.trim().lower()
            if l == "true" or l == "1" or l == "yes" or l == "on":
                return JsonBool(true)
            if l == "false" or l == "0" or l == "no" or l == "off":
                return JsonBool(false)
            return JsonStr(raw)
        case _:
            return JsonStr(raw)

def build_command(c: CommandSpec) -> Command throws ValueError:
    """A command from its spec, checked against its handler.

    c: the spec.
    returns: the command.
    throws ValueError: the parameters do not line up with the handler.
    """
    var ts = parse_type_desc(c.desc)
    if ts.root.kind != "fn":
        raise ValueError("the handler is not a function: " + c.desc)
    var n = len(ts.root.args) - 1
    if n != len(c.params):
        var names: list[str] = []
        for p in c.params:
            names.append(p.name)
        var listed = ", ".join(names)
        raise ValueError(f"the handler takes {n} parameter(s), the command declares {len(c.params)} ({listed})")
    var types: list[TType] = []
    var seen: list[str] = []
    for i in range(n):
        var p = c.params[i]
        var t = ts.root.args[i]
        var inner = t.args[0] if t.kind == "option" or t.kind == "list" else t
        if not value_ok(inner, ts):
            raise ValueError(f"`{p.name}` (parameter {i + 1}) cannot be a {t.spell()}: a command-line value is a number, a bool, a string, a char or a unit enum, an Option of one or a list of one")
        if t.kind == "bool" and p.positional:
            raise ValueError(f"`{p.name}`: a bool is an option (a flag), not a positional argument")
        if t.kind == "list" and p.positional and i != last_positional(c.params):
            raise ValueError(f"`{p.name}`: only the last positional argument takes the rest (a list)")
        if not p.positional and p.short == "" and p.long == "":
            raise ValueError(f"`{p.name}`: an option has a short or a long form")
        for form in [p.short, p.long]:
            if form != "":
                if seen.contains(form):
                    raise ValueError(f"`{form}` is declared twice")
                seen.append(form)
        if p.short != "" and p.short.byte_len() != 2:
            raise ValueError(f"`{p.short}`: a short form is one dash and one character")
        if p.default != "" and t.kind != "bool":
            var errs: list[FieldError] = []
            var v = text_value(t, [p.default], ts, [p.name], errs)
            release_box(v)
            if len(errs) > 0:
                raise ValueError(f"`{p.name}`: the default `{p.default}`: {errs[0].msg}")
        types.append(t.clone())
    var ret = ts.root.args[n]
    if ret.kind != "none" and ret.kind != "int":
        raise ValueError("the handler returns none or an int (the exit code), not " + ret.spell())
    return Command(c.name, c.handler, c.help, c.params.clone(), types, ret.clone(), ts)

def last_positional(ps: list[Spec]) -> int:
    """The index of the last positional argument.

    ps: the parameters.
    returns: it, or -1.
    """
    var last = -1
    for i in range(len(ps)):
        if ps[i].positional:
            last = i
    return last

def text_value(
    t: TType,
    raws: list[str],
    ts: TypeSet,
    loc: list[str],
    errs: var list[FieldError],
) -> int:
    """A parameter's value from its texts (none: absent).

    t: its type.
    raws: its texts.
    ts: the classes and enums.
    loc: its name, for errors.
    errs: the errors.
    returns: the value's box, or 0 with errors recorded.
    """
    if t.kind == "list":
        var items: list[Json] = []
        for r in raws:
            items.append(text_json(t.args[0], r))
        return decode_json(JsonArray(items), t, ts, loc_of(loc), errs)
    if len(raws) == 0:
        return decode_json(JsonNull, t, ts, loc_of(loc), errs)
    var inner = t.args[0] if t.kind == "option" else t
    return decode_json(text_json(inner, raws[len(raws) - 1]), t, ts, loc_of(loc), errs)

class Parsed:
    """A command line read against a command.

    values: each parameter's texts, in the command's order.
    given: whether each parameter was given.
    help: whether -h / --help was met.
    error: the usage error ("" when none).
    """
    values: list[list[str]]
    given: list[bool]
    help: bool = false
    error: str = ""

def parse_line(cmd: Command, args: list[str]) -> Parsed:
    """Read a command's arguments (glibc getopt's way).

    cmd: the command.
    args: the arguments after the command word.
    returns: what they give.
    """
    var n = len(cmd.params)
    var values: list[list[str]] = []
    var given: list[bool] = []
    for i in range(n):
        values.append([])
        given.append(false)
    var out = Parsed(values, given)
    var positional: list[str] = []
    var i = 0
    var done = false
    while i < len(args):
        var a = args[i]
        i += 1
        if done or a == "-" or not a.starts_with("-"):
            positional.append(a)
            continue
        if a == "--":
            done = true
            continue
        if a == "-h" or a == "--help":
            out.help = true
            continue
        if a.starts_with("--"):
            var body = a.byte_slice(2, a.byte_len())
            var eq = body.find("=")
            var key = "--" + (body.byte_slice(0, eq) if eq >= 0 else body)
            var at = -1
            var negated = false
            for k in range(n):
                if cmd.params[k].long == key:
                    at = k
            if at < 0 and key.starts_with("--no-"):
                for k in range(n):
                    if cmd.params[k].long == "--" + key.byte_slice(5, key.byte_len()) and cmd.types[k].kind == "bool":
                        at = k
                        negated = true
            if at < 0:
                out.error = "unknown option " + key
                return out
            if cmd.types[at].kind == "bool":
                if eq >= 0:
                    out.error = "option " + key + " takes no value"
                    return out
                out.values[at] = ["false" if negated else "true"]
                out.given[at] = true
                continue
            var v = ""
            if eq >= 0:
                v = body.byte_slice(eq + 1, body.byte_len())
            elif i < len(args):
                v = args[i]
                i += 1
            else:
                out.error = "option " + key + " needs a value"
                return out
            take(out, cmd, at, v)
            continue
        # short options, grouped: -lv, -n5, -n 5
        var k = 1
        var first = true
        while k < a.byte_len():
            var c = a.byte_slice(k, k + 1)
            var at = -1
            for j in range(n):
                if cmd.params[j].short == "-" + c:
                    at = j
            if at < 0:
                if first and is_number(a):
                    positional.append(a)
                    break
                out.error = "unknown option -" + c
                return out
            first = false
            k += 1
            if cmd.types[at].kind == "bool":
                out.values[at] = ["true"]
                out.given[at] = true
                continue
            var v = ""
            if k < a.byte_len():
                v = a.byte_slice(k, a.byte_len())
            elif i < len(args):
                v = args[i]
                i += 1
            else:
                out.error = "option -" + c + " needs a value"
                return out
            take(out, cmd, at, v)
            break
    # the positional arguments, in order; a list takes the rest
    var p = 0
    for k in range(n):
        if not cmd.params[k].positional:
            continue
        if cmd.types[k].kind == "list":
            while p < len(positional):
                out.values[k].append(positional[p])
                p += 1
            out.given[k] = len(out.values[k]) > 0
        elif p < len(positional):
            out.values[k] = [positional[p]]
            out.given[k] = true
            p += 1
    if p < len(positional):
        out.error = "unexpected argument '" + positional[p] + "'"
    return out

def take(out: var Parsed, cmd: Command, at: int, v: str):
    """Record an option's value (a list option keeps every one, another
    the last).

    out: the parse.
    cmd: the command.
    at: the parameter.
    v: the value.
    """
    if cmd.types[at].kind == "list":
        out.values[at].append(v)
    else:
        out.values[at] = [v]
    out.given[at] = true

def is_number(s: str) -> bool:
    """Whether a text is a number (a negative one, on a command line).

    s: the text.
    returns: it.
    """
    return s.parse_float().is_some()

class Cli:
    """A command-line application: its name, its description, its
    commands.

    prog: the program name.
    about: the one-line description.
    commands: the registered commands.
    errors: the registrations that failed (`run` exits 2 while there is
        one).
    """
    prog: str
    about: str = ""
    commands: list[Command] = []
    errors: list[str] = []

    def add(var self, c: own CommandSpec):
        """Register a command (`cli.add(command("greet", greet, ...))`).

        c: the command.
        """
        try:
            self.commands.append(build_command(c))
        except ValueError as e:
            self.errors.append(c.name + ": " + e.message())

    def find(self, name: str) -> int:
        """A command's index by name.

        name: the subcommand word.
        returns: the index, or -1.
        """
        for i in range(len(self.commands)):
            if self.commands[i].name == name:
                return i
        return -1

    def help_text(self) -> str:
        """The application's help.

        returns: the description, the usage, the commands.
        """
        var out = ""
        if self.about != "":
            out += self.about + "\n\n"
        out += "Usage: " + self.prog + " <command> [options] [args...]\n\nCommands:\n"
        var rows: list[(str, str)] = []
        for c in self.commands:
            rows.append((c.name, c.help))
        out += columns(rows)
        out += "\nRun '" + self.prog + " <command> --help' for a command's options.\n"
        return out

    def command[H](var self, name: str, handler: H, help: str, params: list[Spec]):
        """Register a command: `cli.command(...)` is `cli.add(command(...))`.

        name: the command's word.
        handler: the function it calls.
        help: its one-line help.
        params: its parameters, in the handler's order.
        """
        self.add(command(name, handler, help, params))

    def run(self, args: list[str]) -> int:
        """Run on the arguments (`argv()`, without the program name).

        args: the arguments.
        returns: the exit code: 0 (or the handler's int), 1 when the
            handler raised, 2 for a usage error.
        """
        if len(self.errors) > 0:
            for e in self.errors:
                eprint(self.prog + ": bad command: " + e)
            return 2
        if len(args) == 0:
            eprint(self.help_text())
            return 2
        if args[0] == "-h" or args[0] == "--help":
            print(self.help_text())
            return 0
        var idx = self.find(args[0])
        if idx < 0:
            eprint(self.prog + ": unknown command '" + args[0] + "'")
            eprint(self.help_text())
            return 2
        return self.run_command(self.commands[idx], args[1:])

    def run_command(self, cmd: Command, args: list[str]) -> int:
        """Read, convert and dispatch one command.

        cmd: the command.
        args: the arguments after the command word.
        returns: the exit code.
        """
        var p = parse_line(cmd, args)
        if p.help:
            print(cmd.help_text(self.prog))
            return 0
        if p.error != "":
            return self.usage(cmd, p.error)
        var boxes: list[int] = []
        var errs: list[FieldError] = []
        for i in range(len(cmd.params)):
            var spec = cmd.params[i]
            var t = cmd.types[i]
            var raws = p.values[i]
            if not p.given[i]:
                if t.kind == "bool":
                    raws = [spec.default if spec.default != "" else "false"]
                elif spec.default != "":
                    raws = [spec.default]
                elif t.kind != "option" and t.kind != "list":
                    for b in boxes:
                        release_box(b)
                    var what = ("argument <" + spec.name + ">") if spec.positional else ("option " + (spec.long if spec.long != "" else spec.short))
                    return self.usage(cmd, "missing " + what)
            var label = ("<" + spec.name + ">") if spec.positional else (spec.long if spec.long != "" else spec.short)
            var v = text_value(t, raws, cmd.ts, [label], errs)
            boxes.append(v)
            if v == 0:
                for b in boxes:
                    release_box(b)
                return self.usage(cmd, label + ": " + errs[0].msg)
        var r = call_typed(cmd.handler, boxes)
        for b in boxes:
            release_box(b)
        var code = 0
        if not r.ok:
            eprint("error: " + r.error_name + ": " + r.error_message)
            code = 1
        elif cmd.returns.kind == "int":
            code = value_payload(r.value) & 255
        release_box(r.value)
        return code

    def usage(self, cmd: Command, msg: str) -> int:
        """Report a usage error.

        cmd: the command.
        msg: what is wrong.
        returns: 2.
        """
        eprint(self.prog + " " + cmd.name + ": " + msg)
        eprint("Usage: " + cmd.usage_line(self.prog))
        return 2
