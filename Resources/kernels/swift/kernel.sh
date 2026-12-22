#!/bin/sh
# Builds Memo's Swift session with the Swift on this Mac, then becomes it. $1 is the compiler. See Session.swift.
here=$(dirname "$0"); made="$MEMO_DIR/swift"
mkdir -p "$made" || exit 1
"$1" -swift-version 5 -Onone -suppress-warnings "$here/Session.swift" -Xlinker -export_dynamic -module-name MemoSession -o "$made/session" </dev/null & a=$!
"$1" -swift-version 5 -Onone -suppress-warnings -wmo -parse-as-library -c "$here/Tools.swift" -emit-module -emit-module-path "$made/MemoTools.swiftmodule" -module-name MemoTools -o "$made/tools.o" </dev/null & b=$!
/usr/bin/clang -c "$here/leave.c" -o "$made/leave.o" </dev/null & c=$!
wait $a && wait $b && wait $c || exit 1
exec "$made/session" "$1" "$made"
