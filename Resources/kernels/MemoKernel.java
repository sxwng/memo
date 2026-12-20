// Memo's Java session: runs code blocks one after another through JShell, inside this process. See PROTOCOL.md.
import java.io.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.*;
import java.util.*;
import java.util.regex.*;
import jdk.jshell.*;
import jdk.jshell.SourceCodeAnalysis.*;

public class MemoKernel {
    static final String RS = "\u001e";
    static final String TOKEN = System.getenv("MEMO_TOKEN"), FOLDER = System.getenv("MEMO_DIR");
    static final PrintStream out = new PrintStream(new FileOutputStream(FileDescriptor.out), true, StandardCharsets.UTF_8);
    static final PrintStream err = new PrintStream(new FileOutputStream(FileDescriptor.err), true, StandardCharsets.UTF_8);
    static int count = 0;
    static volatile boolean running = false, stopped = false;
    static JShell shell;

    static void frame(String kind, String argument) {
        System.out.flush();
        out.print(RS + TOKEN + "\t" + kind + "\t" + argument + RS);
        out.flush();
    }

    static void send(String kind, String text) throws IOException {
        Path path = Path.of(FOLDER, "java" + (++count));
        Files.writeString(path, text);
        frame(kind, path.toString());
    }

    record Piece(String source, int offset, Snippet snippet) {}

    static int order(Piece p) {
        if (p.snippet == null) return 3;
        return switch (p.snippet.kind()) { case IMPORT -> 0; case TYPE_DECL -> 1; case METHOD -> 2; default -> 3; };
    }

    static String lineOf(String code, int offset) {
        int at = Math.max(0, Math.min(offset, code.length()));
        int number = (int) code.substring(0, at).chars().filter(c -> c == '\n').count() + 1;
        String[] lines = code.split("\n", -1);
        return "Line " + number + ": " + lines[Math.min(number, lines.length) - 1].strip();
    }

    static String explain(EvalException e) {
        StringBuilder text = new StringBuilder("Exception " + e.getExceptionClassName() + (e.getMessage() == null ? "" : ": " + e.getMessage()));
        int shown = 0;
        for (StackTraceElement frame : e.getStackTrace()) {
            String name = frame.getClassName();
            if (frame.getMethodName().isBlank() || name.startsWith("jdk.jshell") || name.startsWith("jdk.internal") || frame.getMethodName().startsWith("do_it$") || name.equals("MemoKernel")) continue;
            if (++shown > 12) break;
            text.append("\n    at ").append(name.isEmpty() || name.startsWith("REPL") ? "" : name + ".").append(frame.getMethodName());
        }
        if (e.getCause() instanceof EvalException cause) text.append("\nCaused by: ").append(explain(cause));
        return text.toString();
    }

    /** Evaluates one piece; returns false, after reporting, if it failed. */
    static boolean evaluate(Piece piece, String code, boolean last) throws IOException {
        for (SnippetEvent event : shell.eval(piece.source)) {
            if (event.causeSnippet() != null) continue;
            if (event.status() == Snippet.Status.REJECTED) {
                StringBuilder text = new StringBuilder();
                shell.diagnostics(event.snippet()).filter(Diag::isError).limit(6).forEach(d -> {
                    if (!text.isEmpty()) text.append("\n\n");
                    text.append(lineOf(code, piece.offset + (int) Math.max(0, d.getPosition()))).append("\n    ")
                        .append(d.getMessage(Locale.ENGLISH).strip().replace("\n", "\n    "));
                });
                send("error", text.isEmpty() ? "This code isn't valid Java." : text.toString());
                return false;
            }
            if (event.exception() instanceof EvalException e) {
                if (!stopped) {
                    int start = piece.offset + piece.source.length() - piece.source.stripLeading().length();
                    send("error", (piece.snippet == null ? "" : lineOf(code, start) + "\n") + explain(e));
                }
                return false;
            }
            if (event.exception() instanceof UnresolvedReferenceException e) {
                StringBuilder text = new StringBuilder("This uses something that isn't defined yet");
                shell.unresolvedDependencies(e.getSnippet()).forEach(name -> text.append("\n    ").append(name));
                send("error", text.toString());
                return false;
            }
            boolean value = event.snippet().kind() == Snippet.Kind.EXPRESSION && event.snippet().subKind() != Snippet.SubKind.ASSIGNMENT_SUBKIND
                || event.snippet().subKind() == Snippet.SubKind.TEMP_VAR_EXPRESSION_SUBKIND;
            if (last && value && event.value() != null && !event.value().isEmpty() && !piece.source.strip().endsWith(";")) send("result", event.value());
        }
        return true;
    }

    static boolean run(String code) throws IOException {
        // A file's package line has no meaning in a block; blanking it keeps line numbers.
        Matcher pack = Pattern.compile("(?m)^\\s*package\\s+[\\w.]+\\s*;").matcher(code);
        if (pack.find()) code = code.substring(0, pack.start()) + " ".repeat(pack.end() - pack.start()) + code.substring(pack.end());

        SourceCodeAnalysis analysis = shell.sourceCodeAnalysis();
        List<Piece> pieces = new ArrayList<>();
        String rest = code;
        while (!rest.isBlank()) {
            CompletionInfo info = analysis.analyzeCompletion(rest);
            if (info.completeness() == Completeness.EMPTY) break;
            int offset = code.length() - rest.length();
            boolean whole = !info.completeness().isComplete() || info.source() == null;
            String source = whole ? rest : info.source();
            String next = whole ? "" : info.remaining();
            // The analysis may add a missing ";" at the end; the text itself is what was typed.
            String typed = rest.substring(0, rest.length() - next.length());
            List<Snippet> found = analysis.sourceToSnippets(source);
            pieces.add(new Piece(typed.strip().endsWith(";") || whole ? typed : source.endsWith(";") ? typed : source, offset, found.isEmpty() ? null : found.get(0)));
            if (next.length() >= rest.length()) break;
            rest = next;
        }
        Piece tail = pieces.isEmpty() ? null : pieces.get(pieces.size() - 1);
        List<Piece> sorted = new ArrayList<>(pieces);
        sorted.sort(Comparator.comparingInt(MemoKernel::order)); // imports and declarations first, so order doesn't matter
        for (Piece piece : sorted) if (!evaluate(piece, code, piece == tail)) return false;

        // A block that only declares things and has a main method is a whole program: run it.
        if (pieces.isEmpty() || pieces.stream().anyMatch(p -> order(p) == 3)) return true;
        Pattern main = Pattern.compile("\\bvoid\\s+main\\s*\\(\\s*([^)]*)\\)");
        for (Piece piece : pieces) {
            Matcher m = main.matcher(piece.source);
            if (!m.find()) continue;
            String arguments = m.group(1).isBlank() ? "()" : "(new String[0])";
            String call;
            if (piece.snippet instanceof TypeDeclSnippet type) {
                boolean isStatic = Pattern.compile("static\\s[^;{}]*\\bvoid\\s+main").matcher(piece.source).find();
                call = (isStatic ? type.name() : "new " + type.name() + "()") + ".main" + arguments + ";";
            } else call = "main" + arguments + ";";
            return evaluate(new Piece(call, 0, null), code, false);
        }
        return true;
    }

    /** Reads a line byte by byte, so nothing meant for the program's own System.in is swallowed. */
    static String readLine() throws IOException {
        ByteArrayOutputStream line = new ByteArrayOutputStream();
        for (int b; (b = System.in.read()) != '\n';) { if (b < 0) return null; line.write(b); }
        return line.toString(StandardCharsets.UTF_8);
    }

    public static void main(String[] args) throws Exception {
        System.setIn(new FileInputStream(FileDescriptor.in));
        System.setOut(out);
        System.setErr(err);
        shell = JShell.builder().executionEngine("local").build();
        for (String name : List.of("java.io.*", "java.math.*", "java.net.*", "java.nio.file.*", "java.util.*", "java.util.concurrent.*",
                "java.util.function.*", "java.util.regex.*", "java.util.stream.*")) shell.eval("import " + name + ";");
        sun.misc.Signal.handle(new sun.misc.Signal("INT"), s -> { if (running) { stopped = true; shell.stop(); } });
        String start = RS + TOKEN + "\trun\t";
        for (String line; (line = readLine()) != null;) {
            if (!line.startsWith(start)) continue;
            boolean ok = false;
            stopped = false;
            running = true;
            try { ok = run(Files.readString(Path.of(line.substring(start.length())))); }
            catch (Throwable e) { send("error", e.toString()); }
            running = false;
            if (stopped) { ok = false; send("error", "Stopped."); }
            System.err.flush();
            err.print(RS + TOKEN + "\tdone\t" + RS);
            err.flush();
            frame("done", ok ? "ok" : "error");
        }
        System.exit(0);
    }
}
