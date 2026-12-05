# patcli

A typer-like command line for pat: commands whose parameters take their
types from the handler, getopt-style parsing, conversion and validation,
generated help, exit codes. Built on [patdyn](https://github.com/pat-language/patdyn) (type
descriptions, typed dynamic calls).

```pat
from std.args import argv
from patcli.cli import Cli, command, opt, arg

def greet(name: str, times: int, loud: bool, tags: list[str]) -> none:
    ...

var cli = Cli("demo", "a demo")
cli.command("greet", greet, "greet someone", [
    arg("name", "who to greet"),
    opt("-n", "--times", "1", "how many times"),
    opt("-l", "--loud", "", "shout"),
    opt("-t", "--tag", "", "a tag (repeat it)"),
])

def main() -> int:
    return cli.run(argv())
```

- `opt(short, long, default, help)` declares an option, `arg(name,
  help, default = "")` a positional argument, in the handler's parameter
  order. The handler's type (pat's `type_desc`) gives each one's form:
  - `bool`: a flag (`--loud`; `--no-loud` too when the default is
    `"true"`);
  - `int`, `float`, `str`, `char`, an enum of unit variants (its names
    are the choices): a value;
  - `Option[T]`: may be left out (none);
  - `list[T]`: an option given any number of times, or the last
    positional argument taking the rest.
  An empty default makes a value required (but a flag's, an Option's or
  a list's).
- Registration checks the command against its handler: the count, the
  types, the defaults (parsed), the forms (unique, `-x` one letter), a
  bool positional, a list positional that is not last, a result that is
  not none or an int. A failure is in `cli.errors`, and `run` exits 2.
- Parsing reads as glibc's getopt: options anywhere, `-n5` or `-n 5`,
  grouped flags `-lv`, `--times=5` or `--times 5`, `--` ends the
  options, `-` is an argument, and `-3` is an argument when no option is
  `-3`.
- Exit codes: 0, or the handler's `int` result; 1 when the handler
  raised (`error: <Type>: <message>`, a class error's `message()`); 2
  for a usage error (the message and the usage line on stderr).
  `-h`/`--help` prints the help and exits 0.

```
patcli/
  pat.toml    [package] entry = "src/cli.pat"; [pat] commit; deps: patdyn
  src/cli.pat Cli, command, opt, arg, the parser, the help
  tests/      its own project (deps: ../src, ../../patdyn/src)
```

```toml
[dependencies]
patcli = { github = "pat-language/patcli", tag = "v0.1.0" }
patdyn = { github = "pat-language/patdyn", tag = "v0.1.0" }
```

`cli.command(...)` registers a command; `cli.add(command(...))` is the
same command built by the free function `command` first. Compiled modes only: the handler is called through
the runtime's dynamic call, which the interpreter does not have.

## License

Licensed under either of

- Apache License, Version 2.0 ([LICENSE-APACHE](LICENSE-APACHE) or
  <http://www.apache.org/licenses/LICENSE-2.0>)
- MIT license ([LICENSE-MIT](LICENSE-MIT) or
  <http://opensource.org/licenses/MIT>)

at your option.

### Contribution

Unless you explicitly state otherwise, any contribution intentionally
submitted for inclusion in the work by you, as defined in the Apache-2.0
license, shall be dual licensed as above, without any additional terms or
conditions.
