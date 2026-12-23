# Memo's Julia session: runs code blocks one after another in Main. See PROTOCOL.md.
module MemoSession

const TOKEN = pop!(ENV, "MEMO_TOKEN")
const FOLDER = pop!(ENV, "MEMO_DIR")
const RS = '\x1e'
const OUT = stdout
const files = Ref(0)

"What `exit()` does in a block: it ends the block, not the session."
struct Leave <: Exception
    code::Int
end
leave(code = 0) = throw(Leave(code))

function frame(kind, argument = "")
    flush(stdout)
    Libc.flush_cstdio()
    write(OUT, string(RS, TOKEN, '\t', kind, '\t', argument, RS))
    flush(OUT)
end

function send(kind, content)
    path = joinpath(FOLDER, "jl$(files[] += 1)")
    write(path, content)
    frame(kind, path)
end

# MARK: values, shown as pictures or tables if they can be, else as text

struct NoteDisplay <: AbstractDisplay end

# Blocks define types and ways to show them after this file was compiled, so those are looked up at the last moment.
can(mime, x) = Base.invokelatest(showable, mime, x)
function rendered(mime, x)
    io = IOBuffer()
    Base.invokelatest(show, IOContext(io, :limit => true, :displaysize => (30, 100), :color => false, :module => Main), mime, x)
    take!(io)
end

const RICH = [(MIME("image/png"), "image"), (MIME("image/svg+xml"), "html"), (MIME("text/html"), "html")]

function Base.display(d::NoteDisplay, @nospecialize(x))
    for (mime, kind) in RICH
        can(mime, x) && return send(kind, rendered(mime, x))
    end
    send("result", rendered(MIME("text/plain"), x))
end
Base.display(d::NoteDisplay, mime::MIME"image/png", @nospecialize(x)) = send("image", rendered(mime, x))
Base.display(d::NoteDisplay, mime::MIME"image/svg+xml", @nospecialize(x)) = send("html", rendered(mime, x))
Base.display(d::NoteDisplay, mime::MIME"text/html", @nospecialize(x)) = send("html", rendered(mime, x))
Base.display(d::NoteDisplay, mime::MIME"text/plain", @nospecialize(x)) = send("result", rendered(mime, x))

const QUIET = (:function, :struct, :macro, :const, :global, :local, :module, :abstract, :primitive, :using, :import, :export, :public, :for, :while)

"Whether a block that ends with this shows its value. Assignments and definitions don't."
function shows(@nospecialize(ex))
    ex isa Expr || return true
    ex.head in QUIET && return false
    ex.head in (:toplevel, :macrocall) && return isempty(ex.args) || shows(ex.args[end]) # a; b and @inline function …
    !endswith(string(ex.head), "=")
end

# MARK: running

"As in Julia's own prompt, a loop at the top of a block may change the variables outside it."
function soft(@nospecialize(ex))
    ex isa Expr || return ex
    ex.head === :toplevel && return Expr(:toplevel, map(soft, ex.args)...)
    ex.head in (:meta, :import, :using, :export, :public, :module, :error, :incomplete, :thunk, :global) && return ex
    Expr(:block, Expr(:softscope, true), ex)
end

function run(code, name)
    # As if the block were a file beside the note: for include, @__DIR__, and abspath(PROGRAM_FILE) == @__FILE__.
    task_local_storage()[:SOURCE_PATH] = name
    Core.eval(Base, :(PROGRAM_FILE = $name))
    tree = Meta.parseall(code; filename = name)
    # Nothing runs if there is a mistake further down.
    for part in tree.args
        part isa Expr && part.head in (:error, :incomplete) && throw(part.args[1] isa Exception ? part.args[1] : ErrorException("syntax: $(part.args[1])"))
    end
    value, last, line = nothing, nothing, LineNumberNode(1, Symbol(name))
    for part in tree.args
        if part isa LineNumberNode
            line = part
        else
            value, last = Core.eval(Main, Expr(:toplevel, line, soft(part))), part
        end
    end
    value === nothing || occursin(r";\s*(#[^\n]*)?\s*$", code) || !shows(last) || Base.invokelatest(display, value)
    nothing
end

"The error, and the lines of the note's own code that led to it."
function explain(@nospecialize(error), trace, name)
    text = replace(sprint(io -> Base.invokelatest(showerror, IOContext(io, :color => false, :limit => true), error)), name => "Block")
    if occursin("/Cellar/", Sys.BINDIR) && occursin(r"could not load library|failed to precompile"i, text)
        text *= "\nThis Julia is Homebrew's, which can't load some packages, such as Plots. The one from julialang.org can."
    end
    folder, before = joinpath(pwd(), ""), ""
    for at in stacktrace(trace)
        file = string(at.file)
        file == @__FILE__() && break
        startswith(file, folder) || continue
        place = file == name ? "line $(at.line)" : startswith(file, folder * "Block ") ? "an earlier block, line $(at.line)" : "$(file[length(folder)+1:end]), line $(at.line)"
        place *= at.func === Symbol("top-level scope") ? "" : ", in $(at.func)"
        place == before || (text *= "\n    $place") # recursion repeats itself
        before = place
    end
    text
end

function finish(good)
    flush(stdout)
    flush(stderr)
    write(stderr, string(RS, TOKEN, "\tdone\t", RS))
    frame("done", good ? "ok" : "error")
end

function start()
    Base.exit_on_sigint(false)
    ccall(:setpgid, Cint, (Cint, Cint), 0, 0) # so Stop also reaches programs a block started
    get!(ENV, "GKSwstype", "100")             # Plots draws into the note, not in a window
    pushdisplay(NoteDisplay())
    opening = string(RS, TOKEN, "\trun\t")
    blocks = 0
    while true
        line = try
            eof(stdin) && break
            readline(stdin)
        catch error
            error isa InterruptException ? continue : rethrow()
        end
        startswith(line, opening) || continue
        name = joinpath(pwd(), "Block $(blocks += 1)")
        good = false
        try
            run(read(line[length(opening)+1:end], String), name)
            good = true
        catch error
            root = error
            while root isa LoadError
                root = root.error
            end
            if root isa InterruptException
                send("error", "Stopped.")
            elseif root isa Leave
                good = root.code == 0
                good || send("error", "exit($(root.code))")
            else
                send("error", explain(error, catch_backtrace(), name))
            end
        end
        while true
            try
                finish(good)
                break
            catch error
                error isa InterruptException || rethrow()
            end
        end
    end
end

end

using InteractiveUtils # @which, versioninfo and the like, as in Julia's own prompt
const exit = MemoSession.leave
MemoSession.start()
