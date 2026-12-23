"""Memo's Python session: runs code blocks one after another in one shared namespace. See PROTOCOL.md."""
import sys
KERNELS = sys.path.pop(0)  # don't let files next to this script shadow the note's imports

import ast, asyncio, builtins, importlib.util, inspect, itertools, linecache, os, signal, traceback, types

TOKEN = os.environ.pop("MEMO_TOKEN")
FOLDER = os.environ.pop("MEMO_DIR")
# The note's folder comes last, not first as in Jupyter: files beside a note can be imported, but one called random.py or
# numpy.py, which may have come with someone else's notes, can't take the place of the real one.
sys.path.append("")
sys.argv = [""]
os.environ["MPLBACKEND"] = "module://memo_mpl"


class Plots:
    """Finds memo_mpl, which draws plots under the block, here and nowhere else."""

    @staticmethod
    def find_spec(name, path=None, target=None):
        if name == "memo_mpl":
            return importlib.util.spec_from_file_location(name, os.path.join(KERNELS, "memo_mpl.py"))


sys.meta_path.insert(0, Plots)
numbers = itertools.count()
try:
    os.setpgid(0, 0)  # so Stop also reaches programs a block started
except OSError:
    pass
for stream in (sys.stdout, sys.stderr):
    stream.reconfigure(encoding="utf-8", errors="replace", line_buffering=True, write_through=True)
sys.stdin.reconfigure(encoding="utf-8", errors="replace")


def frame(kind, argument=""):
    sys.__stdout__.flush()
    sys.__stdout__.write(f"\x1e{TOKEN}\t{kind}\t{argument}\x1e")
    sys.__stdout__.flush()


def send(kind, content):
    path = os.path.join(FOLDER, f"py{next(numbers)}")
    with open(path, "wb") as file:
        file.write(content if isinstance(content, bytes) else str(content).encode("utf-8", "replace"))
    frame(kind, path)


def display(*values):
    """Shows values the way a block's last line is shown: tables and pictures if they have them, else text."""
    for value in values:
        if value is None:
            continue
        for method, kind in (("_repr_html_", "html"), ("_repr_png_", "image"), ("_repr_svg_", "html")):
            show = None if isinstance(value, type) else getattr(value, method, None)
            if callable(show):
                try:
                    content = show()
                except Exception:
                    continue
                if content:
                    send(kind, content)
                    break
        else:
            send("result", repr(value))


def ask(prompt=""):
    sys.stdout.flush()
    send("input", prompt)
    line = sys.stdin.readline()
    if not line:
        raise EOFError("no input")
    return line.rstrip("\n")


def shell(command):
    import subprocess
    subprocess.run(command, shell=True, stdin=subprocess.DEVNULL)


def notebook_lines(code):
    """Accepts the Jupyter lines people paste: !command, %pip install x, and %magics (ignored)."""
    out = []
    for line in code.split("\n"):
        text = line.lstrip()
        indent = line[: len(line) - len(text)]
        if text.startswith("!"):
            line = f"{indent}__memo_shell__({text[1:].strip()!r})"
        elif text.startswith(("%pip ", "%conda ")):
            command = text[1:].strip()
            if command.startswith("pip "):
                command = f'"{sys.executable}" -m {command}'
            line = f"{indent}__memo_shell__({command!r})"
        elif text.startswith("%"):
            line = indent + "pass"
        out.append(line)
    return "\n".join(out)


main = types.ModuleType("__main__")
main.__dict__.update(display=display, __memo_shell__=shell, __builtins__=builtins)
sys.modules["__main__"] = main
builtins.input = ask
loop = None


def execute(code):
    global loop
    value = eval(code, main.__dict__)
    if code.co_flags & inspect.CO_COROUTINE:
        if loop is None:
            loop = asyncio.new_event_loop()
            asyncio.set_event_loop(loop)
        value = loop.run_until_complete(value)
    return value


def run(source, name):
    flags = ast.PyCF_ALLOW_TOP_LEVEL_AWAIT
    try:
        tree = ast.parse(source, name)
    except SyntaxError:
        changed = notebook_lines(source)
        if changed == source:
            raise
        source = changed
        tree = ast.parse(source, name)
    linecache.cache[name] = (len(source), None, [l + "\n" for l in source.split("\n")], name)
    last = None
    if tree.body and isinstance(tree.body[-1], ast.Expr) and not source.rstrip().endswith(";"):
        last = ast.Expression(tree.body.pop().value)
    if tree.body:
        execute(compile(tree, name, "exec", flags))
    if last is not None:
        value = execute(compile(last, name, "eval", flags))
        if value is not None:
            main.__dict__["_"] = value
            display(value)


def report(error):
    if isinstance(error, SyntaxError) and (error.filename or "").startswith("Block "):
        text = "".join(traceback.format_exception_only(type(error), error))
    else:
        tb = error.__traceback__
        while tb and tb.tb_frame.f_code.co_filename == __file__:
            tb = tb.tb_next
        text = "".join(traceback.format_exception(type(error), error, tb))
    send("error", text.rstrip())


def finish(ok):
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.flush()
        except Exception:
            pass
    sys.__stderr__.write(f"\x1e{TOKEN}\tdone\t\x1e")
    sys.__stderr__.flush()
    frame("done", "ok" if ok else "error")


for count in itertools.count(1):
    while True:
        try:
            line = sys.stdin.readline()
        except KeyboardInterrupt:
            continue
        if not line or line.startswith(f"\x1e{TOKEN}\trun\t"):
            break
    if not line:
        break
    with open(line.rstrip("\n").split("\t", 2)[2], encoding="utf-8") as file:
        text = file.read()
    good = False
    try:
        try:
            run(text, f"Block {count}")
        finally:
            if "memo_mpl" in sys.modules:  # loaded once something has been drawn
                sys.modules["memo_mpl"].show()
        good = True
    except KeyboardInterrupt:
        send("error", "Stopped.")
    except SystemExit as leave:
        good = leave.code in (None, 0)
        if not good:
            send("error", f"exit({leave.code!r})")
    except BaseException as error:
        report(error)
    while True:
        try:
            finish(good)
            break
        except KeyboardInterrupt:
            pass
