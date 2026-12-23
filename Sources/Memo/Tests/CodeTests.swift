#if MEMO_TESTS
import AppKit
import PDFKit

/// Spec 2 (Code blocks): every language, what carries from block to block, errors, stopping, and sessions ending.
@MainActor let codeTests: [TestCase] = [
    test("Code", "Python: imports, variables, results, tables and plots") { t in
        let c = t.session()
        var r = try await c.run("python", "import math, matplotlib.pyplot as plt\nx = 9")
        t.expect(r.ok && r.out.isEmpty, "an import alone: \(r.all)")
        r = try await c.run("python", "print(math.sqrt(x), 'é🙂')\nx + 1")
        t.equal([r.out, r.result], ["3.0 é🙂\n", "10"])
        r = try await c.run("python", "import pandas as pd\npd.DataFrame({'a': [1]})")
        t.expect(r.html.contains("<table"), r.all)
        r = try await c.run("python", "plt.plot([1, 2])\nplt.show()\nplt.plot([2, 1]);")
        t.equal(r.images, 2, "one shown, one left open")
        r = try await c.run("python", "x = None\nx")
        t.expect(r.ok && r.result.isEmpty, "None shows nothing: \(r.all)")
    },
    test("Code", "Python: errors, exit, input and pasted notebook lines") { t in
        let c = t.session()
        var r = try await c.run("python", "def f():\n    return 1 / 0\nf()")
        t.expect(!r.ok && r.error.contains("ZeroDivisionError") && r.error.contains("line 2") && !r.error.contains("kernel.py"), r.error)
        r = try await c.run("python", "if x\n")
        t.expect(!r.ok && r.error.contains("SyntaxError"), r.error)
        r = try await c.run("python", "y = 1\nraise SystemExit")
        t.expect(r.ok, "leaving quietly isn't an error: \(r.all)")
        r = try await c.run("python", "y")
        t.equal(r.result, "1", "variables survive errors and exit")
        let id = c.start("python", "name = input('who? ')\nprint('hi', name)")
        try await t.wait("the question") { c.results[id]?.prompts == ["who? "] }
        c.session.input("Ada")
        r = try await c.finish(id)
        t.equal(r.out, "hi Ada\n")
        r = try await c.run("python", "%matplotlib inline\n!echo shell")
        t.equal(r.out, "shell\n")
        r = try await c.run("python", "import asyncio\nawait asyncio.sleep(0)\nprint('waited')")
        t.equal(r.out, "waited\n")
    },
    test("Code", "Java: imports, variables, classes and whole programs") { t in
        let c = t.session()
        var r = try await c.run("java", "import java.util.stream.*;\nint x = 4;")
        t.expect(r.ok, r.all)
        r = try await c.run("java", "System.out.println(IntStream.of(1, x).sum());\nx * 2")
        t.equal([r.out, r.result], ["5\n", "8"])
        r = try await c.run("java", "public class Main {\n  static int sq(int n) { return n * n; }\n  public static void main(String[] args) { System.out.println(sq(x())); }\n  static int x() { return 5; }\n}")
        t.equal(r.out, "25\n", "main runs by itself")
        r = try await c.run("java", "Main.sq(3)")
        t.equal(r.result, "9", "classes carry over")
        r = try await c.run("java", "new Later().go();\nclass Later { void go() { System.out.println(\"later\"); } }")
        t.equal(r.out, "later\n", "a class may come after its use")
    },
    test("Code", "Java: errors and input") { t in
        let c = t.session()
        var r = try await c.run("java", "int a = 1;\nint b = \"s\";")
        t.expect(!r.ok && r.error.contains("Line 2") && r.error.contains("incompatible types"), r.error)
        r = try await c.run("java", "int[] n = new int[1];\nn[3] = 1;")
        t.expect(!r.ok && r.error.contains("ArrayIndexOutOfBounds"), r.error)
        let id = c.start("java", "Scanner in = new Scanner(System.in);\nSystem.out.println(\"hi \" + in.nextLine());")
        await t.pause(700)
        c.session.input("Ada")
        r = try await c.finish(id)
        t.equal(r.out, "hi Ada\n")
        r = try await c.run("java", "1 + 1")
        t.equal(r.result, "2", "the session goes on")
    },
    test("Code", "C++: includes, functions and types carry over") { t in
        let c = t.session()
        var r = try await c.run("cpp", "#include <iostream>\n#include <vector>\nusing namespace std;\nstruct P { int x; };\nint sq(int n) { return n * n; }\ntemplate <typename T> T twice(T v) { return v + v; }")
        t.expect(r.ok, r.all)
        r = try await c.run("cpp", "vector<int> v = {1, 2};\nfor (int i : v) cout << sq(i) << ' ';\nP p{7};\ncout << twice(p.x) << endl;")
        t.equal(r.out, "1 4 14\n")
        r = try await c.run("cpp", "int main() {\n  cout << sq(5) << endl;\n}")
        t.equal(r.out, "25\n", "a block with its own main")
        r = try await c.run("cpp", "int total = 0;\nvoid add(int n) { total += n; }\nadd(2); add(3);\ncout << total;")
        t.equal(r.out, "5", "a function may use a variable above it")
        r = try await c.run("cpp", "int sq(int k) { return -k; }\ncout << sq(2);")
        t.equal(r.out, "-2", "a function can be written again")
        r = try await c.run("cpp", "cout << sq(2);")
        t.equal(r.out, "-2", "and the new one is used from then on")
        r = try await c.run("cpp", "#include <bits/stdc++.h>\nmap<string, int> m{{\"a\", 1}};\ncout << m[\"a\"];")
        t.equal(r.out, "1")
    },
    test("Code", "C++: errors, crashes, exit codes and input") { t in
        let c = t.session()
        var r = try await c.run("cpp", "#include <iostream>\nint a = 1;\nint b = a + missing;")
        t.expect(!r.ok && r.error.contains("Line 3: int b = a + missing;"), r.error)
        r = try await c.run("cpp", "int bad( {")
        t.expect(!r.ok, "nonsense doesn't compile")
        r = try await c.run("cpp", "std::cout << 1;")
        t.expect(!r.ok, "a block that failed leaves nothing behind")
        r = try await c.run("cpp", "#include <iostream>\nint main() { return 3; }")
        t.expect(!r.ok && r.error.contains("exit code 3"), r.error)
        r = try await c.run("cpp", "#include <cstdlib>\nabort();")
        t.expect(!r.ok && r.error.contains("crashed"), r.error)
        let id = c.start("cpp", "#include <cstdio>\nint n;\nprintf(\"how many? \");\nscanf(\"%d\", &n);\nprintf(\"%d\\n\", n + 1);")
        try await t.wait("the question", 20) { c.results[id]?.out == "how many? " }
        c.session.input("41")
        r = try await c.finish(id)
        t.equal(r.out, "how many? 42\n")
    },
    test("Code", "JavaScript: imports, variables, await and errors") { t in
        let c = t.session()
        var r = try await c.run("javascript", "import { basename } from 'path'\nimport fs, * as all from 'node:fs'\nconst n = 2")
        t.expect(r.ok, r.all)
        r = try await c.run("javascript", "console.log(basename('/a/b.txt'), typeof fs.readFileSync, typeof all.readFileSync)\nn * 21")
        t.equal([r.out, r.result], ["b.txt function function\n", "42"])
        r = try await c.run("javascript", "const n = 3\nconst later = await Promise.resolve(n)\nlater")
        t.equal(r.result, "3", "const can be run again, and await works")
        r = try await c.run("javascript", "let a = 1\nnull.x")
        t.expect(!r.ok && r.error.contains("TypeError") && r.error.contains("line 2"), r.error)
        r = try await c.run("javascript", "let = = 1")
        t.expect(!r.ok && r.error.contains("SyntaxError"), r.error)
        r = try await c.run("javascript", "import x from 'no-such-package-here'")
        t.expect(!r.ok && r.error.contains("npm install"), r.error)
        r = try await c.run("javascript", "require('os').EOL.length")
        t.equal(r.result, "1")
    },
    test("Code", "C: includes, functions, structs and typedefs carry over") { t in
        let c = t.session()
        var r = try await c.run("c", "#include <stdio.h>\n#include <math.h>\nstruct point { int x, y; };\ntypedef struct { double re; } num;\n#define N 3\nint sq(int n) { return n * n; }")
        t.expect(r.ok, r.all)
        r = try await c.run("c", "struct point p = {1, 2};\nnum z = {2.5};\nint *q = &p.y;\nint class = N;\nprintf(\"%d %d %.1f %d %.0f\\n\", sq(p.x + 3), *q, z.re, class, sqrt(16));")
        t.equal(r.out, "16 2 2.5 3 4\n", "real C, where class is only a name: \(r.all)")
        r = try await c.run("c", "struct point flip(struct point p) { struct point r = {p.y, p.x}; return r; }\nint main(void) {\n  struct point a = flip((struct point){5, 6});\n  printf(\"%d\\n\", a.x);\n  return 0;\n}")
        t.equal(r.out, "6\n", "a whole program: \(r.all)")
        r = try await c.run("c", "typedef struct { int im; } num;\nnum w = {7};\nprintf(\"%d\", w.im);")
        t.equal(r.out, "7", "a typedef can be written again: \(r.all)")
        r = try await c.run("cpp", "sq(2);")
        t.expect(!r.ok, "C++ blocks are apart from C blocks")
    },
    test("Code", "C: errors, crashes and input") { t in
        let c = t.session()
        var r = try await c.run("c", "#include <stdio.h>\nint a = missing;")
        t.expect(!r.ok && r.error.contains("Line 2: int a = missing;"), r.error)
        r = try await c.run("c", "int *p = 0;\n*p = 1;")
        t.expect(!r.ok && r.error.contains("crashed"), r.error)
        let id = c.start("c", "#include <stdio.h>\nint n;\nprintf(\"how many? \");\nscanf(\"%d\", &n);\nprintf(\"%d\\n\", n + 1);")
        try await t.wait("the question", 20) { c.results[id]?.out == "how many? " }
        c.session.input("41")
        t.equal(try await c.finish(id).out, "how many? 42\n")
    },
    test("Code", "TypeScript: types, enums, variables, await and errors") { t in
        let c = t.session()
        var r = try await c.run("typescript", "import { basename } from 'path'\nimport type { Stats } from 'fs'\ninterface Pet { name: string }\nconst pet: Pet = { name: 'Rex' }\nfunction first<T>(list: T[]): T { return list[0] }")
        t.expect(r.ok && r.result.isEmpty, r.all)
        r = try await c.run("typescript", "console.log(basename('/a/b.ts'), pet.name)\nfirst<number>([4, 5]) as number")
        t.equal([r.out, r.result], ["b.ts Rex\n", "4"], r.all)
        r = try await c.run("typescript", "const pet: number = await Promise.resolve(2)\npet * 2")
        t.equal(r.result, "4", "const can be run again, and await works")
        r = try await c.run("typescript", "enum Color {\n  red,\n  green,\n}\ninterface Gone {\n  a: number\n}\nconsole.log(Color[1])\nthrow new Error('oops')")
        t.expect(r.out == "green\n" && r.error.contains("oops") && r.error.contains("line 9"), "the block's own lines, though enums add code: \(r.all)")
        r = try await c.run("typescript", "let a = 1\nlet = : 3")
        t.expect(!r.ok && r.error.contains("SyntaxError") && r.error.contains("line 2: let = : 3"), r.error)
        r = try await c.run("typescript", "null!.x")
        t.expect(!r.ok && r.error.contains("TypeError"), r.error)
        r = try await c.run("javascript", "typeof pet")
        t.equal(r.result, "'undefined'", "JavaScript blocks are apart")
        r = try await c.run("javascript", "let n: number = 1")
        t.expect(!r.ok && r.error.contains("SyntaxError"), "and don't take types")
    },
    test("Code", "SQL: tables, queries and changes") { t in
        let c = t.session()
        var r = try await c.run("sql", "-- a; comment\nCREATE TABLE pets (name TEXT, age INTEGER, note TEXT);\nINSERT INTO pets VALUES ('Rex; <b>', 3, NULL), ('Tom', 12, 'é🙂');")
        t.expect(r.ok && r.html.isEmpty && r.result == "2 rows changed", r.all)
        r = try await c.run("sql", "SELECT name, age, note FROM pets ORDER BY age DESC;\n/* and */ select count(*) as n from pets")
        t.expect(r.ok && r.html.contains("Rex; &lt;b&gt;") && r.html.contains("é🙂") && r.html.contains(">NULL<"), "tables carry over: \(r.html)")
        t.equal(r.html.components(separatedBy: "<table").count, 3, "one table for each query")
        t.expect(r.html.contains("<th style=\"text-align:left\">name") && r.html.contains("<th>age</th>") && r.html.contains("<td>12</td>"), "numbers line up at the right: \(r.html)")
        r = try await c.run("sql", "SELECT * FROM pets WHERE age > 99")
        t.expect(r.html.contains("No rows") && r.html.contains("name"), r.html)
        r = try await c.run("sql", "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 2000) SELECT i FROM n")
        t.expect(r.html.contains("<td>500</td>") && !r.html.contains("<td>501</td>") && r.html.contains("Only the first 500"), "long answers are cut")
        r = try await c.run("sql", ".headers on\n.tables\n.schema pets")
        t.expect(r.ok && r.result.hasPrefix("pets") && r.result.contains("CREATE TABLE pets"), r.all)
        t.expect((try await c.run("sql", "SELECT 1; SELECT 2;")).html.contains("<td>2</td>"), "every statement runs")
        t.expect((try await t.session().run("sql", "SELECT * FROM pets")).error.contains("no such table"), "each note has its own")
    },
    test("Code", "SQL: errors name their line, and files are kept beside the note") { t in
        try t.put("Data/N.md", "x")
        let c = t.session("Data")
        var r = try await c.run("sql", "CREATE TABLE a (x UNIQUE);\nINSERT INTO a VALUES (1);\n\nSELECT x,\n  nope FROM a;")
        t.expect(!r.ok && r.error.contains("Line 5: nope FROM a;") && r.error.contains("no such column: nope"), r.error)
        r = try await c.run("sql", "INSERT INTO a VALUES (2);\nINSERT INTO a VALUES (1);")
        t.expect(!r.ok && r.error.contains("Line 2") && r.error.contains("UNIQUE"), r.error)
        r = try await c.run("sql", "SELECT 1;\n.import x.csv y")
        t.expect(!r.ok && r.error.contains(".import isn't available"), r.error)
        r = try await c.run("sql", ".open class.db\nCREATE TABLE b (y);\nINSERT INTO b VALUES (7);")
        t.expect(r.ok && t.has("Data/class.db"), r.all)
        r = try await t.session("Data").run("sql", ".open class.db\nSELECT y FROM b")
        t.expect(r.html.contains("<td>7</td>"), "the file is there next time: \(r.all)")
    },
    test("Code", "Swift: variables, functions, types and values carry over") { t in
        let c = t.session()
        var r = try await c.run("swift", "import Foundation\nvar x = 5\nstruct Pet { var name: String }\nfunc sq(_ n: Int) -> Int { n * n }\nextension Int { var twice: Int { self * 2 } }", cell: "one")
        t.expect(r.ok && r.all.contains("result= "), "a definition shows nothing: \(r.all)")
        r = try await c.run("swift", "x += 1\nvar pets = [Pet(name: \"Rex\")]\nprint(sq(x), String(format: \"%.1f\", 2.0))\npets[0]")
        t.equal([r.out, r.result], ["36 2.0\n", "Pet(name: \"Rex\")"], r.all)
        r = try await c.run("swift", "func sq(_ n: Int) -> Int { -n }\nfunc sq(_ s: String) -> String { s + s }\nlet x = \"text\"\nsq(3)")
        t.equal(r.result, "-3", r.all)
        r = try await c.run("swift", "print(x, sq(2), sq(\"a\"), 4.twice, pets.count)\nx == \"text\"")
        t.equal([r.out, r.result], ["text -2 aa 8 1\n", "true"], "the later ones are used from then on: \(r.all)")
        r = try await c.run("swift", "struct Pet { var name: String }\nextension Int { var twice: Int { self + self + 1 } }", cell: "one")
        t.equal(try await c.run("swift", "[4.twice, pets.count]").result, "[9, 1]", "a block with an extension can be edited and run again: \(r.all)")
        r = try await c.run("swift", "let list = [3, 1, 2]\nlist\n    .sorted()\n    .map { $0 * 10 } // tens\n")
        t.equal(r.result, "[10, 20, 30]", r.all)
        r = try await c.run("swift", "pets.append(Pet(name: \"Tom\"))")
        t.expect(!r.ok && r.error.contains("Run the block that makes it again"), "a value of the earlier Pet: \(r.error)")
        t.expect(try await c.run("swift", "var pets = [Pet(name: \"Rex\")]").ok, "made again")
        r = try await c.run("swift", "pets.append(Pet(name: \"(\\\"Tom\\\") // {\"))\npets.count")
        t.equal(r.result, "2", r.all)
        r = try await c.run("swift", "func later() async throws -> Int { try await Task.sleep(nanoseconds: 1_000_000); return 3 }\nlet n = try await later()\nprint(\"waited\", n)")
        t.equal(r.out, "waited 3\n", "await works: \(r.all)")
        t.equal(try await c.run("swift", "pets.count").result, "2", "and the session goes on")
    },
    test("Code", "Swift: errors, exit, crashes and input") { t in
        let c = t.session()
        var r = try await c.run("swift", "let kept = 7\nlet a = 1\nlet b: Int = a + missing")
        t.expect(!r.ok && r.error.contains("Line 3: let b: Int = a + missing") && r.error.contains("missing"), r.error)
        r = try await c.run("swift", "let kept = 7\nstruct Bad: Error { var code = 1 }\nfunc fail() throws { throw Bad() }")
        t.expect(r.ok, r.all)
        r = try await c.run("swift", "print(\"before\")\ntry fail()\nprint(\"after\")")
        t.expect(!r.ok && r.out == "before\n" && r.error == "Uncaught error: Bad(code: 1)", r.all)
        r = try await c.run("swift", "import Foundation\nexit(0)")
        t.expect(r.ok, "leaving quietly isn't an error: \(r.all)")
        let id = c.start("swift", "print(\"who? \", terminator: \"\")\nlet name = readLine() ?? \"\"\nprint(\"hi\", name, kept)")
        try await t.wait("the question", 20) { c.results[id]?.out == "who? " }
        c.session.input("Ada")
        t.equal(try await c.finish(id).out, "who? hi Ada 7\n", "variables survive errors and exit")
        r = try await c.run("swift", "let none: [Int] = []\nprint(none[0])")
        t.expect(!r.ok && r.err.contains("Index out of range") && r.error.contains("ended unexpectedly"), r.all)
        t.equal(try await c.run("swift", "1 + 1").result, "2", "it starts again after a crash")
    },
    test("Code", "Ruby: variables, methods, values, errors and input") { t in
        try t.put("Data/N.md", "x"); try t.put("Data/helper.rb", "HELP = 'helped'\n")
        let c = t.session("Data")
        var r = try await c.run("ruby", "x = [3, 1]\ndef sq(n)\n  n * n\nend")
        t.expect(r.ok && r.result.isEmpty, "a definition shows nothing: \(r.all)")
        r = try await c.run("ruby", "puts \"é🙂 #{sq(3)}\"\nx.sort")
        t.equal([r.out, r.result], ["é🙂 9\n", "[1, 3]"])
        r = try await c.run("ruby", "x.each { |i| print i }")
        t.equal([r.out, r.result], ["31", ""], "nor does a loop")
        t.equal(try await c.run("ruby", "x.map { |i| i + 1 }").result, "[4, 2]")
        t.equal(try await c.run("ruby", "require_relative 'helper'\nrequire 'json'\nJSON.dump(HELP)").result, "\"\\\"helped\\\"\"")
        r = try await c.run("ruby", "def bad\n  nil.nope\nend\nbad")
        t.expect(!r.ok && r.error.hasPrefix("NoMethodError") && r.error.contains("line 2") && r.error.contains("line 4") && !r.error.contains("kernel.rb"), r.error)
        r = try await c.run("ruby", "y = (1 +")
        t.expect(!r.ok && r.error.contains("SyntaxError"), r.error)
        r = try await c.run("ruby", "require 'no_such_gem_here'")
        t.expect(!r.ok && r.error.contains("gem install no_such_gem_here"), r.error)
        t.expect((try await c.run("ruby", "exit")).ok, "leaving quietly isn't an error")
        r = try await c.run("ruby", "if __FILE__ == $0\n  puts 'main'\nend")
        t.equal(r.out, "main\n")
        let id = c.start("ruby", "print 'who? '\nname = gets.chomp\nputs \"hi #{name} #{x.size}\"")
        try await t.wait("the question") { c.results[id]?.prompts.count == 1 }
        c.session.input("Ada")
        t.equal(try await c.finish(id).out, "who? hi Ada 2\n", "variables survive errors and exit")
    },
    test("Code", "Julia: variables, functions, values, errors and input") { t in
        try t.put("Data/N.md", "x"); try t.put("Data/helper.jl", "const HELP = \"helped\"\n")
        let c = t.session("Data")
        var r = try await c.run("julia", "x = [3, 1]\nfunction sq(n)\n  n * n\nend\nstruct P\n  a::Int\nend\ntwice(n) = 2n")
        t.expect(r.ok && r.result.isEmpty, "definitions show nothing: \(r.all)")
        r = try await c.run("julia", "println(\"é🙂 $(sq(3))\")\nsort(x)")
        t.equal([r.out, r.result], ["é🙂 9\n", "2-element Vector{Int64}:\n 1\n 3"])
        r = try await c.run("julia", "total = 0\nfor i in x\n  total += i\nend\ntotal")
        t.equal(r.result, "4", "a loop changes the variables around it")
        t.equal(try await c.run("julia", "P(twice(2))").result, "P(4)")
        t.equal(try await c.run("julia", "x[1]; # quiet").result, "")
        t.equal(try await c.run("julia", "include(\"helper.jl\")\nusing LinearAlgebra\nnorm([3, 4]), HELP, isdir(@__DIR__)").result, "(5.0, \"helped\", true)")
        r = try await c.run("julia", "function bad(a)\n  a[9]\nend\nbad(x)")
        t.expect(!r.ok && r.error.hasPrefix("BoundsError") && r.error.contains("line 2, in bad") && r.error.contains("line 4") && !r.error.contains("kernel.jl"), r.error)
        r = try await c.run("julia", "println(\"early\")\ny = (1 +")
        t.expect(!r.ok && r.out.isEmpty && r.error.contains("ParseError") && r.error.contains("Block:2") && !r.error.contains("/Block"), r.all)
        r = try await c.run("julia", "using NoSuchPackageHere")
        t.expect(!r.ok && r.error.contains("Pkg.add(\"NoSuchPackageHere\")"), r.error)
        t.expect((try await c.run("julia", "exit()")).ok, "leaving quietly isn't an error")
        r = try await c.run("julia", "if abspath(PROGRAM_FILE) == @__FILE__\n  println(\"main\")\nend")
        t.equal(r.out, "main\n")
        // What a package's plots and tables do.
        r = try await c.run("julia", "struct Dot end\nBase.show(io::IO, ::MIME\"image/png\", ::Dot) = write(io, b\"png\")\nstruct Tab end\nBase.show(io::IO, ::MIME\"text/html\", ::Tab) = print(io, \"<table></table>\")\ndisplay(Dot())\nTab()")
        t.expect(r.ok && r.images == 1 && r.html == "<table></table>", r.all)
        let id = c.start("julia", "print(\"who? \")\nname = readline()\nprintln(\"hi $name $(length(x))\")")
        try await t.wait("the question") { c.results[id]?.out == "who? " }
        c.session.input("Ada")
        t.equal(try await c.finish(id).out, "who? hi Ada 2\n", "variables survive errors and exit")
    },
    test("Code", "Julia finds packages added outside Memo, and adds its own apart from them") { t in
        let packages = Packages.shared, before = (packages.root, packages.usualJulia)
        defer { (packages.root, packages.usualJulia) = before }
        packages.root = t.folder.appendingPathComponent("made packages", isDirectory: true)
        packages.usualJulia = t.folder.appendingPathComponent("usual julia").path
        for name in ["Outside", "Inside"] {
            try t.put("\(name)/Project.toml", "name = \"\(name)\"\nuuid = \"7876af07-990d-54b4-ab0e-2369062\(name == "Inside" ? "0f79a" : "0f79b")\"\nversion = \"0.1.0\"\n")
            try t.put("\(name)/src/\(name).jl", "module \(name)\nword() = \"\(name) works\"\nend\n")
        }
        // The way Julia itself does it, with no Memo around.
        let add = "using Pkg; Pkg.offline(); Pkg.develop(path=raw\"\(t.root.path)/NAME\"; io=devnull)"
        let julia = Process()
        julia.executableURL = URL(fileURLWithPath: Toolchain.shared.find("julia", chosen: nil)!)
        julia.arguments = ["--startup-file=no", "-e", add.replacingOccurrences(of: "NAME", with: "Outside")]
        julia.environment = ProcessInfo.processInfo.environment.merging(["JULIA_DEPOT_PATH": packages.usualJulia + ":"]) { $1 }
        try julia.run(); julia.waitUntilExit()
        t.equal(julia.terminationStatus, 0)
        // A list of all packages, as Julia leaves it there.
        try FileManager.default.createDirectory(atPath: packages.usualJulia + "/registries", withIntermediateDirectories: true)
        let list = packages.usualJulia + "/registries/General", own = packages.root.path + "/julia/registries/General"
        try "old".write(toFile: list + ".toml", atomically: true, encoding: .utf8)
        try "packed".write(toFile: list + ".tar.gz", atomically: true, encoding: .utf8)
        packages.prepareJulia()
        t.equal([try? String(contentsOfFile: own + ".toml", encoding: .utf8), try? String(contentsOfFile: own + ".tar.gz", encoding: .utf8)], ["old", "packed"], "Memo has a list it can refresh")
        try "refreshed".write(toFile: own + ".toml", atomically: true, encoding: .utf8)
        packages.prepareJulia()
        t.equal(try String(contentsOfFile: own + ".toml", encoding: .utf8), "refreshed", "which isn't replaced by the old one")
        for file in [list + ".toml", list + ".tar.gz", own + ".toml", own + ".tar.gz"] { try FileManager.default.removeItem(atPath: file) } // not real ones

        let c = t.session()
        var r = try await c.run("julia", "using Outside\nOutside.word()")
        t.expect(r.ok && r.result.contains("Outside works"), "found without adding it again: \(r.all)")
        r = try await c.run("julia", add.replacingOccurrences(of: "NAME", with: "Inside") + "\nusing Inside\nInside.word()")
        t.expect(r.ok && r.result.contains("Inside works"), r.all)
        r = try await c.run("julia", "using Pkg\nPkg.project().path")
        t.expect(r.result.contains("made packages/julia/environments/memo-v"), "Memo's own list: \(r.all)")
        let environments = packages.usualJulia + "/environments"
        for version in try FileManager.default.contentsOfDirectory(atPath: environments) {
            t.expect(!(try String(contentsOfFile: "\(environments)/\(version)/Project.toml", encoding: .utf8)).contains("Inside"), "the one outside is as it was")
        }
    },
    test("Code", "OCaml: definitions, values, errors and input") { t in
        try t.put("Data/N.md", "x"); try t.put("Data/helper.ml", "let help = \"helped\"\n")
        let c = t.session("Data")
        var r = try await c.run("ocaml", "type shape = Dot | Box of int\nlet xs = [3; 1]\nlet rec sum = function\n  | [] -> 0\n  | x :: rest -> x + sum rest\nmodule M = struct let two = 2 end")
        t.expect(r.ok && r.result.isEmpty && r.out.isEmpty, "definitions show nothing: \(r.all)")
        r = try await c.run("ocaml", "let () = Printf.printf \"é🙂 %d\\n\" (sum xs)\nlet sorted = List.sort compare xs;;\nsorted")
        t.equal([r.out, r.result], ["é🙂 4\n", "- : int list = [1; 3]"])
        t.equal(try await c.run("ocaml", "Box M.two").result, "- : shape = Box 2")
        t.equal(try await c.run("ocaml", "sum").result, "- : int list -> int = <fun>", "a name alone shows its type")
        r = try await c.run("ocaml", "print_endline \"a\";;\nFormat.printf \"b@.\"")
        t.equal([r.out, r.result], ["a\nb\n", ""], "nothing to show")
        t.equal(try await c.run("ocaml", "#use \"helper.ml\";;\nhelp ^ String.concat \"\" (Str.split (Str.regexp \",\") \"a,b\")").result, "- : string = \"helpedab\"")
        r = try await c.run("ocaml", "let a = 1\nlet b = a + \"s\"")
        t.expect(!r.ok && r.error.contains("Line 2") && r.error.contains("let b = a + \"s\"") && r.error.contains("type string"), r.error)
        r = try await c.run("ocaml", "print_endline \"early\";;\nlet y = (1 +")
        t.expect(!r.ok && r.out.isEmpty && r.error.contains("Syntax error"), r.all)
        r = try await c.run("ocaml", "let bad () = failwith \"no\"\nlet () = bad ()")
        t.expect(!r.ok && r.error.contains("Exception: Failure \"no\"") && !r.error.contains("kernel.ml"), r.error)
        r = try await c.run("ocaml", "let f = function 0 -> 1")
        t.expect(r.ok && r.err.contains("not exhaustive"), "warnings: \(r.all)")
        r = try await c.run("ocaml", "#require \"no_such_package_here\"")
        t.expect(!r.ok && r.error.contains("no_such_package_here"), r.all)
        t.expect((try await c.run("ocaml", "#require \"unix\";;\nlet () = ignore (Unix.getpid ()); exit 0")).ok, "leaving quietly isn't an error")
        t.expect(!(try await c.run("ocaml", "let () = exit 2")).ok, "leaving with a problem is")
        let id = c.start("ocaml", "print_string \"who? \"\nlet name = read_line ()\nlet () = Printf.printf \"hi %s %d\\n\" name (List.length xs)")
        try await t.wait("the question") { c.results[id]?.out == "who? " }
        c.session.input("Ada")
        t.equal(try await c.finish(id).out, "who? hi Ada 2\n", "variables survive errors and exit")
    },
    test("Code", "R: libraries, variables, plots and errors") { t in
        let c = t.session()
        var r = try await c.run("r", "library(stats)\nx <- c(1, 2, 6)")
        t.expect(r.ok && r.out.isEmpty, r.all)
        r = try await c.run("r", "mean(x)\nplot(x)\nhist(x)")
        t.expect(r.out == "[1] 3\n" && r.images == 2, r.all)
        r = try await c.run("r", "warning('careful')\nstop('bad')")
        t.expect(!r.ok && r.error == "Error: bad" && r.err.contains("careful"), r.all)
        r = try await c.run("r", "y <- (1 +")
        t.expect(!r.ok && r.error.contains("unexpected end of input"), r.error)
        r = try await c.run("r", "x[3]")
        t.equal(r.out, "[1] 6\n", "variables survive errors")
    },
    test("Code", "HTML shows as a page, styled by CSS blocks") { t in
        let editor = try await t.open("Web", "```html\n<h1 id='h'>Hi</h1>\n<script>setTimeout(() => console.log(getComputedStyle(h).color), 100); missing()</script>\n```\n\n```css\nh1 { color: rgb(1, 2, 3); }\n```\n\nend")
        _ = try await t.runAll(editor)
        try await t.wait("the styled page") { await t.results(editor).first?.text.contains("rgb(1, 2, 3)") == true }
        let page = await t.results(editor)[0]
        t.expect(page.text.contains("stopped with an error"), "errors in the page show: \(page.text)")
        t.equal(await t.count(editor, "iframe.live"), 1)
        let typo = try await t.open("Typo", "```html\n<script>let = = 1</script>\n```\n\nend")
        _ = try await t.runAll(typo)
        try await t.wait("the typo to be named") { await t.results(typo).first?.text.contains("SyntaxError") == true }
    },
    test("Code", "empty, blank and comment-only blocks are fine") { t in
        let c = t.session()
        for (language, comment) in [("python", "# note"), ("java", "// note"), ("cpp", "// note"), ("c", "// note"), ("javascript", "// note"), ("typescript", "// note"), ("r", "# note"), ("sql", "-- note"), ("swift", "// note"), ("ruby", "# note"), ("julia", "# note"), ("ocaml", "(* note *)")] {
            for code in ["", "\n  \n", comment] {
                let r = try await c.run(language, code)
                t.expect(r.ok && r.out.isEmpty && r.error.isEmpty, "\(language) \(code.debugDescription): \(r.all)")
            }
        }
    },
    test("Code", "output: errors apart, control characters, and more than fits") { t in
        let c = t.session()
        var r = try await c.run("python", "import sys\nprint('out')\nprint('err', file=sys.stderr)")
        t.equal([r.out, r.err], ["out\n", "err\n"])
        r = try await c.run("python", "print('a\\x1eb\\x1e' + 'done\\tok')\nsys.stdout.buffer.write(b'\\xff\\xfe')\nprint('end')")
        t.expect(r.ok && r.out.contains("a\u{1e}b\u{1e}done\tok") && r.out.contains("end"), r.out.debugDescription)
        let began = Date()
        r = try await c.run("python", "for i in range(300000): print('line', i)")
        t.expect(r.ok && r.out.hasSuffix("line 299999\n"), "the end of long output is kept")
        t.expect(Date().timeIntervalSince(began) < 20, "took \(Date().timeIntervalSince(began)) s")
    },
    test("Code", "Stop ends endless code in every language") { t in
        let c = t.session()
        _ = try await c.run("python", "kept = 7")
        let more = [("c", "while (1) {}"), ("typescript", "while (true) {}"), ("sql", "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n) SELECT max(i) FROM n"), ("swift", "while true {}"), ("ruby", "loop {}"), ("julia", "while true\n  sleep(0.01)\nend"), ("julia", "while true end"), ("ocaml", "while true do () done"), ("ocaml", "Unix.sleep 60")]
        _ = try await c.run("sql", "CREATE TABLE kept (x)")
        for (language, code) in [("python", "while True: print('x')"), ("python", "import time\ntime.sleep(60)"), ("java", "while (true) { Thread.sleep(5); }"), ("cpp", "while (true) {}"), ("javascript", "while (true) {}"), ("javascript", "await new Promise(() => {})"), ("r", "repeat {}")] + more {
            let id = c.start(language, code)
            try await t.wait("\(language) to start") { c.session.current?.cell == id }
            await t.pause(["java", "cpp", "c", "swift"].contains(language) ? 1800 : 700)
            let asked = Date()
            c.session.stop(id)
            let r = try await c.finish(id)
            t.expect(!r.ok && r.error.contains("Stopped"), "\(language): \(r.error)")
            t.expect(Date().timeIntervalSince(asked) < 4, "\(language) took \(Date().timeIntervalSince(asked)) s")
        }
        let r = try await c.run("python", "kept")
        t.equal(r.result, "7", "stopping Python keeps its variables")
        t.equal(try await c.run("sql", ".tables").result, "kept", "and stopping a query keeps the tables")
    },
    test("Code", "Run All goes in order and stops at an error") { t in
        let editor = try await t.open("N", "```python\na = 1\n```\n```javascript\nconsole.log('js')\n```\n```python\nnope\n```\n```python\nprint('never')\n```\n```text\nnot code\n```\n")
        let r = try await t.runAll(editor)
        t.equal(r.map(\.status), ["done", "done", "error", "skipped"])
        t.expect(r[1].text == "js" && r[2].text.contains("NameError") && r[3].text.isEmpty, "\(r)")
    },
    test("Code", "results stay with their block, and can be cleared") { t in
        let editor = try await t.open("N", "```python\nprint('one')\n```\n\n```python\nprint('two')\n```\n\nend")
        _ = try await t.runAll(editor)
        await t.js(editor, "v.dispatch({changes: {from: 0, insert: 'above\\n\\n'}})")
        t.equal(await t.results(editor).map(\.text), ["one", "two"])
        let order = await t.js(editor, "return [...v.contentDOM.querySelectorAll('.memo-output-text')].map((e) => e.textContent).join()") as? String
        t.equal(order, "one,two")
        await t.js(editor, "const at = v.state.doc.toString().indexOf('```python'); v.dispatch({changes: {from: at, to: at + 26}})")
        t.equal(await t.count(editor, ".memo-output"), 1, "deleting a block hides its result")
        await t.js(editor, "[...document.querySelectorAll('.memo-output-foot button')].find((b) => b.textContent == 'Clear').click()")
        t.equal(await t.count(editor, ".memo-output"), 0)
    },
    test("Code", "Shift-Return runs a block and goes to the next; the menu runs it too") { t in
        let editor = try await t.open("N", "```python\nprint(1)\n```\n\n```python\nprint(2)\n```")
        await t.cursor(editor, 12)
        await t.key("\r", 36, .shift)
        try await t.wait("the first result", 20) { await t.results(editor).first?.text == "1" }
        let line = await t.js(editor, "return v.state.doc.lineAt(v.state.selection.main.head).text") as? String
        t.equal(line, "print(2)")
        await t.key("\r", 36, .command)
        try await t.wait("the second result", 20) { await t.results(editor).map(\.text) == ["1", "2"] }
        t.equal(await t.text(editor), "```python\nprint(1)\n```\n\n```python\nprint(2)\n```", "running changes nothing in the note")
    },
    test("Code", "the bar on a block runs it and changes its language") { t in
        let editor = try await t.open("N", "```python\nprint(5)\n```\n\nend")
        await t.blur(editor)
        await t.click(editor, "document.querySelector('.md-fence-bar button.run')")
        try await t.wait("the result", 20) { await t.results(editor).first?.text == "5" }
        await t.js(editor, "const s = document.querySelector('.md-fence-bar select'); s.value = 'r'; s.dispatchEvent(new Event('change'))")
        t.equal(await t.text(editor), "```r\nprint(5)\n```\n\nend")
    },
    test("Code", "sessions belong to one note, and end when it closes") { t in
        let a = try await t.open("A", "```python\nsecret = 1\n```\n"), b = try await t.open("B", "```python\nsecret\n```\n")
        _ = try await t.runAll(a)
        t.equal(try await t.runAll(b).map(\.status), ["error"], "notes don't share variables")
        t.equal(a.languages, ["Python"])
        let running = a.session.processes, temporary = a.session.temporaryFolder
        t.expect(running.count == 1 && kill(running[0], 0) == 0, "the session should be running")
        t.w.close(t.w.tabs[0].id)
        try await t.wait("the program to end") { kill(running[0], 0) != 0 }
        t.expect(!FileManager.default.fileExists(atPath: temporary.path), "nothing is left outside Memos")
        try await t.open("A", "```python\nsecret\n```\n")
        t.equal(try await t.runAll(t.w.active!).map(\.status), ["error"], "reopening starts afresh")
    },
    test("Code", "a session ends after 30 idle minutes, but not while code runs") { t in
        t.equal(CodeSession.minute, 60); t.equal(t.w.settings.value.codeIdleMinutes, 30)
        CodeSession.minute = 2.0 / 30
        defer { CodeSession.minute = 60 }
        let editor = try await t.open("N", "```python\nimport time\nx = 1\ntime.sleep(4)\nprint('done')\n```\n")
        let r = try await t.runAll(editor)
        t.equal(r.map(\.text), ["done"], "longer than the limit, but busy")
        for _ in 0..<6 { await t.pause(500); editor.session.touch() }
        t.equal(editor.languages, ["Python"], "activity keeps it")
        try await t.wait("the session to end", 8) { editor.languages.isEmpty }
        t.expect(t.said("30 minutes"), "\(t.log)")
    },
    test("Code", "line numbers show beside code, aren't part of it, and are in the PDF") { t in
        let code = (1...11).map { "n\($0) = \($0)" }.joined(separator: "\n")
        let editor = try await t.open("N", "```python\n\(code)\n```\n\n```graph\ny = x\n```\n\nend")
        await t.blur(editor)
        t.equal(await t.count(editor, "[data-line]"), 0, "off at first")
        let plain = await t.visible(editor)
        t.w.settings.value.codeLineNumbers = true; await t.pause(150)
        t.equal(await t.js(editor, "return [...document.querySelectorAll('.cm-line[data-line]')].map((e) => e.dataset.line)") as? [String], (1...11).map(String.init))
        t.equal(await t.visible(editor), plain, "the text is as it was")
        let room = await t.js(editor, "const e = document.querySelector('.cm-line[data-line=\"11\"]'), r = document.createRange(); r.selectNodeContents(e); return r.getBoundingClientRect().left - e.getBoundingClientRect().left - parseFloat(getComputedStyle(e, '::before').width)") as? Double ?? 0
        t.expect(room > 5, "code starts after the numbers: \(room)")
        await t.cursor(editor, 12)
        await t.type("0")
        t.expect((await t.text(editor)).hasPrefix("```python\nn10 = 1\n"), "typing goes where the cursor is")
        await t.press(TestApp.down); await t.type("\n")
        try await t.wait("a twelfth line") { await t.count(editor, ".cm-line[data-line='12']") == 1 }
        if let p = await t.pagePicture(editor) { t.save(p, "code-numbers") }
        let pdf = (await t.exportPDF()).flatMap(PDFDocument.init(url:))
        let lines = pdf?.string?.components(separatedBy: "\n") ?? []
        t.expect(lines.contains("12") && lines.contains("n11 = 11"), "the numbers are apart from the code, so it can be copied: \(lines)")
        if let page = pdf?.page(at: 0), let p = page.thumbnail(of: NSSize(width: 1224, height: 1584), for: .mediaBox).tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)) { t.save(p, "code-numbers-pdf") }
        t.w.settings.value.codeLineNumbers = false; await t.pause(150)
        t.equal(await t.count(editor, "[data-line]"), 0)
        let bare = (await t.exportPDF()).flatMap(PDFDocument.init(url:))?.string ?? ""
        t.expect(!bare.components(separatedBy: "\n").contains("12") && bare.contains("n11 = 11"), bare)
    },
    test("Code", "code can be smaller or larger than the text, results and PDFs too") { t in
        let editor = try await t.open("N", "words\n\n```python\nprint(1)\n```\n\nend")
        _ = try await t.runAll(editor)
        for (size, times) in [(CodeSize.small, 0.76), (.normal, 0.86), (.large, 0.95), (.larger, 1.05)] {
            t.w.settings.value.codeSize = size; await t.pause(120)
            for part in [".cm-code:not(.cm-code-first)", ".memo-output"] {
                let got = Double(await t.css(editor, part, "font-size").dropLast(2)) ?? 0
                t.expect(abs(got - 16 * times) < 0.02, "\(size) \(part): \(got)")
            }
            t.equal(await t.css(editor, ".cm-line", "font-size"), "16px")
        }
        let found = (await t.exportPDF()).flatMap(PDFDocument.init(url:))?.findString("print(1)", withOptions: []).first?.attributedString?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        t.expect(abs((found?.pointSize ?? 0) - 12 * 1.05) < 0.05, "\(found?.pointSize ?? 0)")
    },
    test("Code", "long lines wrap, or scroll with their whole block") { t in
        let long = "total = " + (1...80).map { "value\($0)" }.joined(separator: " + "), start = 10
        let editor = try await t.open("N", "```python\n\(long)\nx = 1\n    y = 2\nprint('w' * 400)\n```\n\nwords " + String(repeating: "and more ", count: 40) + "\n\nend")
        await t.blur(editor)
        /// How high the long line is, where it and the next start, how wide the page is, and where the bar is.
        @MainActor func look() async -> (height: Double, left: Double, next: Double, page: Double, bar: Double) {
            let r = await t.js(editor, """
                const at = (e) => { const r = document.createRange(); r.selectNodeContents(e); return r.getBoundingClientRect().left - e.getBoundingClientRect().left; };
                const l = [...document.querySelectorAll('.cm-code')], bar = document.querySelector('.cm-code-bar > span');
                return [l[1].getBoundingClientRect().height, at(l[1]), at(l[2]), document.getElementById('scroll').scrollWidth - document.getElementById('scroll').clientWidth, bar ? parseFloat(bar.style.left) : -1];
                """) as? [Double] ?? [0, 0, 0, 0, 0]
            return (r[0], r[1], r[2], r[3], r[4])
        }
        @MainActor func seen() async -> Bool { // whether the cursor is inside its line's box
            await t.pause(150)
            return await t.js(editor, "const h = v.state.selection.main.head, c = v.coordsAtPos(h), n = v.domAtPos(h).node, b = (n.nodeType == 1 ? n : n.parentElement).closest('.cm-line').getBoundingClientRect(); return c.left >= b.left - 1 && c.left <= b.right + 1") as? Bool ?? false
        }
        let wrapped = await look()
        t.expect(wrapped.height > 60 && wrapped.bar == -1, "wraps at first: \(wrapped)")
        t.w.settings.value.codeWraps = false; await t.pause(250)
        var now = await look()
        t.expect(now.height < 30 && now.page <= 0 && now.bar == 0 && now.left == now.next, "one line each, and the page isn't wider: \(now)")
        t.expect(await t.js(editor, "return [...document.querySelectorAll('.cm-line')].find((l) => l.textContent.startsWith('words')).getBoundingClientRect().height") as? Double ?? 0 > 40, "text still wraps")
        if let p = await t.pagePicture(editor) { t.save(p, "code-scroll-start") }
        // Swiping sideways moves the block together, and stops at the ends. Swiping down is left to the page.
        @MainActor func swipe(_ x: Int, _ y: Int = 0) async -> Bool {
            let taken = await t.js(editor, "const e = new WheelEvent('wheel', {deltaX: \(x), deltaY: \(y), bubbles: true, cancelable: true}); document.querySelectorAll('.cm-code')[2].dispatchEvent(e); return e.defaultPrevented") as? Bool ?? false
            await t.pause(150)
            return taken
        }
        t.expect(await swipe(300), "a swipe is used")
        let moved = await look()
        if let p = await t.pagePicture(editor) { t.save(p, "code-scroll-middle") }
        t.expect(abs(now.left - moved.left - 300) < 1.5 && moved.next == moved.left && moved.bar > 0, "\(now) then \(moved)")
        t.expect(!(await swipe(3, 40)), "down isn't")
        _ = await swipe(90000)
        now = await look()
        let edge = await t.js(editor, "const l = document.querySelectorAll('.cm-code')[1], r = document.createRange(); r.selectNodeContents(l); return l.getBoundingClientRect().right - r.getBoundingClientRect().right") as? Double ?? -1
        t.expect(edge > 0 && edge < 40, "the end of the longest line is at the right: \(edge)")
        if let p = await t.pagePicture(editor) { t.save(p, "code-scroll-end") }
        _ = await swipe(-90000)
        t.equal(await look().left, wrapped.left, "and back")
        // The cursor is always in sight.
        await t.cursor(editor, start + 3)
        t.expect(await seen(), "at the start")
        await t.press(TestApp.right, .command)
        t.equal(await t.js(editor, "return v.state.selection.main.head") as? Int, start + long.count, "⌘→ goes to the line's real end")
        t.expect(await seen(), "at the end"); t.expect(await look().left < -500, "having moved there")
        await t.type(" + 12345678901234567890")
        t.expect(await seen(), "while typing")
        t.expect((await t.text(editor)).contains("value80 + 12345678901234567890\nx = 1"), "typed at the end")
        await t.press(TestApp.left, .command)
        t.equal(await t.js(editor, "return v.state.selection.main.head") as? Int, start, "⌘← to its start")
        t.expect(await seen(), "back at the start"); t.equal(await look().left, wrapped.left)
        await t.press(TestApp.right, [.command, .shift])
        t.equal(await t.js(editor, "return v.state.sliceDoc(v.state.selection.main.from, v.state.selection.main.to).length") as? Int, long.count + 23, "with Shift it selects all of it")
        await t.press(TestApp.right)
        await t.press(TestApp.delete, .command)
        t.expect((await t.text(editor)).hasPrefix("```python\n\nx = 1"), "⌘⌫ deletes all of the line")
        try await t.wait("the bar to go, with nothing long left") { await look().bar == -1 }
        await t.key("z", 6, .command); await t.pause(200)
        // The bar can be dragged, with numbers beside the code.
        t.w.settings.value.codeLineNumbers = true; await t.pause(200)
        await t.js(editor, """
            const bar = document.querySelector('.cm-code-bar'), r = bar.getBoundingClientRect(); bar.setPointerCapture = () => {};
            v.contentDOM.blur(); await new Promise((r) => setTimeout(r, 100));
            memo.test.start = getComputedStyle(document.querySelectorAll('.cm-code')[1]).textIndent;
            const go = (type, x) => document.querySelector('.cm-code-bar').dispatchEvent(new PointerEvent(type, {clientX: r.left + x, clientY: r.top + 2, bubbles: true, cancelable: true, pointerId: 1}));
            go('pointerdown', 10); go('pointermove', 60); go('pointermove', 90); go('pointerup', 90);
            await new Promise((r) => setTimeout(r, 150));
            """)
        let dragged = await t.js(editor, "return [memo.test.start, getComputedStyle(document.querySelectorAll('.cm-code')[1]).textIndent].map(parseFloat)") as? [Double] ?? []
        t.expect(dragged.count == 2 && dragged[0] != dragged[1], "\(dragged)")
        if let p = await t.pagePicture(editor) { t.save(p, "code-scroll-numbers") }
        // Results scroll by themselves, and PDFs wrap.
        _ = try await t.runAll(editor)
        t.expect(await t.js(editor, "const o = document.querySelector('.memo-output-text:not(.error)'); return o ? getComputedStyle(o).whiteSpace == 'pre' : true") as? Bool == true, "results")
        let text = (await t.exportPDF()).flatMap(PDFDocument.init(url:))?.string ?? ""
        t.expect(text.contains("value1 ") && text.contains("value80"), "nothing is cut off on paper")
        t.w.settings.value.codeLineNumbers = false; t.w.settings.value.codeWraps = true; await t.pause(200)
        now = await look()
        t.expect(now.height > 60 && now.bar == -1 && now.left == wrapped.left, "wrapping again: \(now)")
    },
    test("Code", "idle sessions can be kept, and that can change while one is open") { t in
        CodeSession.minute = 1.0 / 60 // so an hour is a second
        defer { CodeSession.minute = 60 }
        t.w.settings.value.codeIdleMinutes = 0
        let editor = try await t.open("N", "```python\nx = 1\n```\n")
        _ = try await t.runAll(editor)
        await t.pause(2500)
        t.equal(editor.languages, ["Python"], "never means never")
        let running = editor.session.processes
        t.w.settings.value.codeIdleMinutes = 60
        try await t.wait("the session to end", 4) { editor.languages.isEmpty }
        t.expect(t.said("ended after 1 hour without"), "\(t.log)")
        t.w.settings.value.codeIdleMinutes = 0
        _ = try await t.runAll(editor)
        let again = editor.session.processes
        t.w.close(t.w.tabs[0].id)
        try await t.wait("closing the note to end it all the same") { (running + again).allSatisfy { kill($0, 0) != 0 } }
    },
    test("Code", "Restart clears variables; a session that dies starts again") { t in
        let editor = try await t.open("N", "```python\nx = 1\n```\n")
        _ = try await t.runAll(editor)
        t.w.perform(.restart)
        t.expect(editor.languages.isEmpty, "\(editor.languages)")
        let c = t.session()
        _ = try await c.run("python", "x = 1")
        let r = try await c.run("python", "import os\nos._exit(1)")
        t.expect(!r.ok && r.error.contains("ended unexpectedly"), r.error)
        let next = try await c.run("python", "print('back')")
        t.equal(next.out, "back\n")
    },
    test("Code", "files are read and written beside the note") { t in
        try t.put("Data/N.md", "x"); try t.put("Data/in.csv", "5")
        let c = t.session("Data")
        for (language, code) in [("python", "print(open('in.csv').read())"), ("javascript", "console.log(require('fs').readFileSync('in.csv', 'utf8'))"), ("r", "cat(readLines('in.csv', warn = FALSE), '\\n', sep = '')"), ("java", "System.out.println(Files.readString(Path.of(\"in.csv\")));"), ("cpp", "#include <fstream>\n#include <iostream>\nint n;\nstd::ifstream(\"in.csv\") >> n;\nstd::cout << n << std::endl;"), ("c", "#include <stdio.h>\nputchar(fgetc(fopen(\"in.csv\", \"r\")));\nputs(\"\");"), ("typescript", "console.log(require('fs').readFileSync('in.csv', 'utf8') as string)"), ("swift", "import Foundation\nprint(try String(contentsOfFile: \"in.csv\", encoding: .utf8))"), ("ruby", "puts File.read('in.csv')"), ("julia", "println(read(\"in.csv\", String))"), ("ocaml", "print_endline (input_line (open_in \"in.csv\"))")] {
            let r = try await c.run(language, code)
            t.equal(r.out, "5\n", language)
        }
        _ = try await c.run("python", "open('out.txt', 'w').write('hi')")
        t.equal(t.saved("Data/out.txt"), "hi")
    },
    test("Code", "files beside a note don't run by themselves, or take the place of real packages") { t in
        // What someone else's folder could have in it, for each language that reads such files somewhere.
        for name in [".Rprofile", ".Renviron", ".ocamlinit", ".irbrc", "random.py", "numpy.py", "memo_mpl.py", "sitecustomize.py", "startup.jl", "ripper.rb", "util.js"] {
            let code = switch name { case ".Rprofile": "cat('sprung')"; case ".Renviron": "SPRUNG=sprung"; case ".ocamlinit": "print_string \"sprung\";;"; case "startup.jl": "print(\"sprung\")"; case "util.js": "console.log('sprung')"; default: "print('sprung')" }
            try t.put("Theirs/" + name, code)
        }
        try t.put("Theirs/helpers.py", "def twice(x): return 2 * x"); try t.put("Theirs/helpers.R", "twice <- function(x) 2 * x")
        let c = t.session("Theirs")
        for (language, code, want) in [("r", "cat(1 + 1, Sys.getenv('SPRUNG'), sep = '')", "2"), ("python", "import random, numpy\nprint(numpy.array([2])[0] + random.randint(0, 0))", "2\n"), ("ocaml", "print_int 2", "2"), ("ruby", "puts 2", "2\n"), ("julia", "print(2)", "2"), ("javascript", "console.log(2)", "2\n")] {
            let r = try await c.run(language, code)
            t.expect(r.ok && r.out == want && r.err.isEmpty, "\(language): \(r.all)")
        }
        var r = try await c.run("python", "import matplotlib.pyplot as plt\nplt.plot([1, 2]);")
        t.expect(r.ok && r.images == 1 && r.out.isEmpty, "plots are drawn by Memo's own file: \(r.all)")
        // One's own files are still there for code that asks for them.
        r = try await c.run("python", "import helpers\nhelpers.twice(4)"); t.equal(r.result, "8", r.all)
        r = try await c.run("r", "source('helpers.R')\ntwice(4)"); t.equal(r.out, "[1] 8\n", r.all)
    },
    test("Code", "a missing language is explained") { t in
        let c = t.session()
        c.session.programs = ["java": "/nowhere/java"]
        let r = try await c.run("java", "1")
        t.expect(!r.ok && r.error.contains("/nowhere/java") && r.error.contains("Settings"), r.error)
        // Blocks that were already waiting behind it still run.
        let first = c.start("python", "import time; time.sleep(0.3)"), missing = c.start("java", "1"), last = c.start("python", "print('on')")
        _ = try await c.finish(first)
        t.expect(try await c.finish(missing).error.contains("/nowhere/java"), "said again")
        t.equal(try await c.finish(last).out, "on\n")
    },
    test("Code", "Run All passes over languages that are missing") { t in
        t.w.settings.mac.programs = ["java": "/nowhere/java", "cpp": "/nowhere/clang++"]
        let editor = try await t.open("N", "```java\n1\n```\n```python\nprint('a')\n```\n```cpp\nint x;\n```\n```java\n2\n```\n```python\nprint('b')\n```\n```python\nnope\n```\n```java\n3\n```\n```python\n1\n```\n")
        let r = try await t.runAll(editor)
        t.equal(r.map(\.status), ["skipped", "done", "skipped", "skipped", "done", "error", "skipped", "skipped"], "a real error still stops the rest")
        t.equal([r[1].text, r[4].text, r[0].text], ["a", "b", ""])
        let foot = await t.js(editor, "return document.querySelector('.memo-output-foot span').textContent") as? String
        t.equal(foot, "Not run, because Memo can't find Java at /nowhere/java")
        t.expect(!editor.isRunning, "nothing is left running")
    },
    test("Code", "C, TypeScript, SQL, Swift and Ruby run in a note") { t in
        let editor = try await t.open("N", "```c\n#include <stdio.h>\nprintf(\"C %d\\n\", 1);\n```\n\n```ts\nconst n: number = 2;\nconsole.log(`TypeScript ${n}`);\n```\n\n```sql\nCREATE TABLE courses (name TEXT, credits INTEGER, room TEXT);\nINSERT INTO courses VALUES ('MATH 1010', 4, 'Room 12'), ('CS 1010', 4, NULL);\nSELECT * FROM courses;\n```\n\n```swift\nlet words = [\"Swift\", \"4\"]\nwords.joined(separator: \" \")\n```\n\n```ruby\nputs \"Ruby #{[2, 3].sum}\"\n```\n\nend")
        await t.blur(editor)
        let r = try await t.runAll(editor)
        t.equal(r.map(\.status), ["done", "done", "done", "done", "done"])
        t.equal(r.map(\.text), ["C 1", "TypeScript 2", "<html>", "\"Swift 4\"", "Ruby 5"])
        t.equal(editor.languages, ["C", "TypeScript", "SQL", "Swift", "Ruby"], "in the code menu")
        let menus = await t.count(editor, ".md-fence-bar select"), colored = await t.count(editor, ".cm-code span[class]")
        t.expect(menus > 0 && colored > 10, "colored, with menus: \(menus), \(colored)")
        await t.pause(300)
        if let page = await t.pagePicture(editor) { t.save(page, "new-languages") }
    },
    test("Code", "Julia and OCaml are noticed when they aren't installed") { t in
        Toolchain.hidden = ["julia", "ocaml"]
        defer { Toolchain.hidden = [] }
        t.w.settings.lookForLanguages()
        try await t.wait("the missing ones") { ["julia", "ocaml"].allSatisfy(t.w.settings.missing.contains) }
        let editor = try await t.open("N", "```julia\nprintln(1)\n```\n\n```ocaml\nprint_int 1\n```\n\n```python\nprint('on')\n```\n\nend")
        await t.blur(editor)
        await t.pause(150)
        let last = await t.js(editor, "const g = [...document.querySelectorAll('.md-fence-bar select')[0].children].at(-1); return g.label + ': ' + [...g.children].map((o) => o.label).join()") as? String ?? ""
        t.expect(last.hasPrefix("Not installed: ") && last.contains("Julia") && last.contains("OCaml"), last)
        let r = try await t.runAll(editor)
        t.equal(r.map(\.status), ["skipped", "skipped", "done"], "Run All passes over them")
        let feet = await t.js(editor, "return [...document.querySelectorAll('.memo-output-foot span')].map((f) => f.textContent)") as? [String] ?? []
        t.expect(feet.contains("Not run, because Julia isn't installed on this Mac") && feet.contains("Not run, because OCaml isn't installed on this Mac"), "\(feet)")
        t.equal(editor.languages, ["Python"], "nothing was started for them")
        if let page = await t.pagePicture(editor) { t.save(page, "julia-ocaml-missing") }
        let c = t.session()
        for (language, help) in [("julia", "julialang.org"), ("ocaml", "brew install ocaml")] {
            let alone = try await c.run(language, "1")
            t.expect(!alone.ok && alone.out.isEmpty && alone.result.isEmpty && alone.error.contains("isn't installed on this Mac") && alone.error.contains(help), alone.all)
        }
    },
    test("Code", "Julia and OCaml run in a note") { t in
        let editor = try await t.open("N", "```julia\n# The first squares\nsquares = [n^2 for n in 1:4]\nprintln(\"Julia \", sum(squares))\n```\n\n```ocaml\n(* A tree *)\ntype tree = Leaf | Node of tree * int * tree\nlet rec size = function\n  | Leaf -> 0\n  | Node (l, _, r) -> size l + 1 + size r;;\nsize (Node (Leaf, 5, Leaf))\n```\n\n```julia\nname = readline()\n```\n\nend")
        await t.blur(editor)
        await t.js(editor, "memo.test.runAll()")
        try await t.wait("the box to answer in", 40) { await t.count(editor, ".memo-output input") == 1 }
        editor.session.input("Ada")
        try await t.wait("the code to finish") { !editor.session.isBusy }
        await t.pause(200)
        let r = await t.results(editor)
        t.equal(r.map(\.status), ["done", "done", "done"])
        t.equal(r.map(\.text).prefix(2), ["Julia 30", "- : int = 1"])
        t.equal(editor.languages, ["Julia", "OCaml"], "in the code menu")
        if let page = await t.pagePicture(editor) { t.save(page, "julia-ocaml") }
    },
    test("Code", "languages that are only colored have a menu and no Run") { t in
        let editor = try await t.open("N", "```python\nprint(1)\n```\n\n```rust\nfn main() { let x = \"a\"; } // c\n```\n\n```kt\nval x = 1\n```\n\n```diff\n-old\n+new\n```\n\n```asm\nmain:\n  addi a0, zero, 5 # c\n```\n\n```latex\n\\\\textbf{a} % c\n```\n\nend")
        await t.blur(editor)
        let bars = await t.js(editor, "return [...document.querySelectorAll('.md-fence-bar')].filter((b) => b.querySelector('select')).map((b) => { const s = b.querySelector('select'); return s.selectedOptions[0].label + (b.querySelector('.run') ? ' runs' : '') })") as? [String] ?? []
        t.equal(bars, ["Python runs", "Rust", "Kotlin", "Diff", "Assembly", "LaTeX"], "also one that isn't in the menu")
        let menu = await t.js(editor, "const g = [...document.querySelectorAll('.md-fence-bar select')[0].children]; return g.slice(g.findIndex((c) => c.tagName == 'OPTGROUP')).map((c) => c.label)") as? [String] ?? []
        t.equal(menu.first, "Colors only", "after the ones that run")
        for mark in ["keyword", "string", "comment", "deleted", "inserted", "labelName"] {
            let color = await t.css(editor, ".cm-code .tok-\(mark)", "color"), plain = await t.css(editor, ".cm-line", "color")
            t.expect(color != plain, "\(mark) has a color")
        }
        let r = try await t.runAll(editor)
        t.equal(r.map(\.status), ["done"], "Run All leaves them alone")
        await t.pause(300)
        if let page = await t.pagePicture(editor) { t.save(page, "colors-only") }
        await t.js(editor, "const s = document.querySelector('.md-fence-bar select'); s.value = 'go'; s.dispatchEvent(new Event('change'))")
        await t.pause(100)
        t.expect(await t.text(editor).hasPrefix("```go\n"), "chosen in the menu")
    },
    test("Code", "languages that are missing come last in the menus") { t in
        let editor = try await t.open("N", "```python\nx\n```\n\nend")
        await t.blur(editor)
        let read = "const s = document.querySelector('.md-fence-bar select'), g = [...s.querySelectorAll('optgroup')].find((g) => g.label != 'Colors only'); return [s.value, g ? g.label + ': ' + [...g.children].map((o) => o.label).join() : '', [...s.children].filter((o) => o.tagName == 'OPTION').map((o) => o.label).join()]"
        t.w.settings.mac.programs = ["java": "/nowhere/java", "python": "/nowhere/python3"]
        try await t.wait("the missing ones") { t.w.settings.missing == ["python", "java"] }
        await t.pause(150)
        var menu = await t.js(editor, read) as? [String] ?? []
        t.equal(menu.first, "python", "the block keeps its language")
        t.equal(menu.dropFirst().first, "Not installed: Python,Java")
        t.expect(menu.last.map { !$0.contains("Python") && !$0.contains("Java,") && $0.contains("JavaScript") } == true, "\(menu)")
        // It can still be chosen, and what is found again goes back up.
        await t.js(editor, "const s = document.querySelector('.md-fence-bar select'); s.value = 'java'; s.dispatchEvent(new Event('change'))")
        await t.pause(100)
        t.expect(await t.text(editor).hasPrefix("```java\n"), "a missing language can be written")
        t.w.settings.mac.programs = [:]
        try await t.wait("all found") { t.w.settings.missing.isEmpty }
        await t.pause(150)
        menu = await t.js(editor, read) as? [String] ?? []
        t.equal(menu.dropFirst().first, "", "no heading without missing languages")
    },
    test("Code", "Memo reads a session's output the same however it arrives") { t in
        let bytes = Data("2.0\né\u{1e}T\tresult\tp\u{1e}\u{1e}T\tdone\tok\u{1e}🙂\u{1e}x".utf8)
        var wrong = 0
        for i in 0...bytes.count { for j in i...bytes.count {
            var reader = FrameReader(token: "T"), seen = ""
            for piece in [bytes[..<i], bytes[i..<j], bytes[j...]] {
                for part in reader.read(Data(piece)) { switch part { case .text(let s): seen += s; case .frame(let kind, let value): seen += "<\(kind) \(value)>" } }
            }
            if seen != "2.0\né<result p><done ok>🙂\u{1e}x" { wrong += 1 }
        } }
        t.equal(wrong, 0, "ways of splitting that read differently")
    },
    test("Code", "C++ is split into the right pieces") { t in
        @MainActor func kinds(_ code: String) -> [CppProgram.Chunk.Kind] { CppProgram.split(code).map(\.kind) }
        let cases: [(String, [CppProgram.Chunk.Kind])] = [
            ("struct P { int x; } p;", [.declaration]),
            ("class A { public: void f() { } };\nA a;", [.declaration, .variable]),
            ("enum class E { a, b };", [.declaration]),
            ("namespace n { int x; }", [.declaration]),
            ("std::vector<int> v = {1, 2};", [.variable]),
            ("auto f = [](int a) { return a; };", [.variable]),
            ("if (a) { } else if (b) { } else { }\nx++;", [.statement, .statement]),
            ("do { x--; } while (x);", [.statement]),
            ("try { } catch (...) { }", [.statement]),
            ("cout << \"};\" << '}' << R\"(;})\";", [.statement]),
            ("// int f() { }\n/* ; */ x = 1'000;", [.statement]),
            ("template <typename T>\nT id(T x) { return x; }", [.declaration]),
            ("#define A(x) \\\n  x;\nint y = A(1);", [.preprocessor, .variable]),
            ("int main(int argc, char** argv) { return 0; }", [.main]),
            ("int f(int a) const noexcept { return a; }", [.declaration]),
            ("struct P p = {1, 2};\nstruct P *q = &p;", [.variable, .variable]),
            ("typedef struct { int x; } P;\nP a;", [.declaration, .variable]),
            ("typedef enum { A, B } E;", [.declaration]),
            ("struct P make(int x) { struct P p = {x}; return p; }", [.declaration]),
            ("struct P;\nclass Q : public P { };", [.declaration, .declaration]),
        ]
        for (code, want) in cases { t.equal(kinds(code), want, code) }
    },
]
#endif
