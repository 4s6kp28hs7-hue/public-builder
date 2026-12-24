import UIKit

// MARK: - The languages of the editor
//
// Every file has a language (from its extension or its name, see FileTypes.swift). Python, HTML, CSS,
// JavaScript, JSON and SQL have their own colors (Editor.swift and WebSyntax.swift); every other language is
// described here by its words, comments and strings, and colored by the same small engine (GenericSyntax).
// It works while typing, line by line, like the rest of the editor.

struct SyntaxLanguage: RawRepresentable, Hashable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ id: String) { rawValue = id }

    static let python = SyntaxLanguage("python")
    static let html = SyntaxLanguage("html")
    static let css = SyntaxLanguage("css")
    static let javascript = SyntaxLanguage("javascript")
    static let json = SyntaxLanguage("json")
    static let sql = SyntaxLanguage("sql")
    static let shell = SyntaxLanguage("shellscript")
    static let plain = SyntaxLanguage("plaintext")

    static func of(_ path: String) -> SyntaxLanguage { SyntaxLanguage(FileTypes.languageID(path)) }

    // the name in the status bar (Language Mode), as VS Code writes it
    var displayName: String { LanguageCatalog.name(rawValue) }
}

// One language: the words to color and how its comments and strings are written (regular expressions)
struct LangSpec {
    let name: String
    var keywords: [String] = []
    var types: [String] = []          // built-in types → builtin color
    var constants: [String] = []      // true, false, null… → constant color
    var builtins: [String] = []       // built-in functions/objects → builtin color
    var comments: [String] = []       // patterns of the comments
    var strings: [String] = []        // patterns of the strings
    var caseInsensitive = false
    var capsAreTypes = false          // Words starting with a capital letter are types (C family, Swift, Java…)
    var calls = true                  // name( → function color
    var extra: [(String, KeyPath<SyntaxTheme, UInt32>)] = []   // anything else (sections, keys, decorators…)
}

enum LanguageCatalog {
    // building blocks of the patterns
    static let dq = #""(?:[^"\\\n]|\\.)*""#
    static let sq = #"'(?:[^'\\\n]|\\.)*'"#
    static let bt = #"`(?:[^`\\]|\\.)*`"#
    static let tdq = "\"\"\"[\\s\\S]*?\"\"\""
    static let tsq = #"'''[\s\S]*?'''"#
    static let slashC = #"//[^\n]*"#
    static let blockC = #"/\*[\s\S]*?\*/"#
    static let hashC = #"#[^\n]*"#
    static let dashC = #"--[^\n]*"#
    static func line(_ start: String) -> String { NSRegularExpression.escapedPattern(for: start) + #"[^\n]*"# }

    static let cKeywords = ["if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue",
                            "return", "goto", "struct", "union", "enum", "typedef", "sizeof", "static", "extern",
                            "const", "volatile", "register", "inline", "restrict", "auto"]
    static let cTypes = ["int", "long", "short", "char", "float", "double", "void", "signed", "unsigned", "bool",
                         "size_t", "ssize_t", "int8_t", "int16_t", "int32_t", "int64_t", "uint8_t", "uint16_t",
                         "uint32_t", "uint64_t", "FILE", "wchar_t", "_Bool"]
    static let cppKeywords = cKeywords + ["class", "namespace", "using", "public", "private", "protected", "virtual",
                                          "override", "final", "template", "typename", "new", "delete", "try", "catch",
                                          "throw", "operator", "friend", "explicit", "mutable", "constexpr", "noexcept",
                                          "decltype", "static_cast", "dynamic_cast", "reinterpret_cast", "const_cast",
                                          "co_await", "co_return", "co_yield", "concept", "requires", "export", "import", "module"]
    static let cppTypes = cTypes + ["string", "vector", "map", "set", "unordered_map", "unordered_set", "pair",
                                    "array", "list", "deque", "queue", "stack", "optional", "tuple", "unique_ptr",
                                    "shared_ptr", "std", "wstring", "string_view"]
    static let jsKeywords = ["break", "case", "catch", "class", "const", "continue", "debugger", "default", "delete",
                             "do", "else", "export", "extends", "finally", "for", "function", "if", "import", "in",
                             "instanceof", "let", "new", "of", "return", "super", "switch", "throw", "try", "typeof",
                             "var", "void", "while", "with", "yield", "async", "await", "static", "from", "as", "get", "set"]
    static let cDirectives: (String, KeyPath<SyntaxTheme, UInt32>) =
        (#"(?m)^\s*#\s*(include|define|undef|ifdef|ifndef|if|elif|else|endif|pragma|error|warning|import)\b[^\n]*"#, \.keyword)
    static let decorators: (String, KeyPath<SyntaxTheme, UInt32>) = (#"@[A-Za-z_][\w.]*"#, \.builtin)
    static let dollarVars: (String, KeyPath<SyntaxTheme, UInt32>) = (#"\$\{?[A-Za-z_][\w]*\}?|\$[0-9@#?*!$]"#, \.constant)

    static let specs: [String: LangSpec] = buildSpecs()

    private static func buildSpecs() -> [String: LangSpec] {
        var d: [String: LangSpec] = [:]
        d["c"] = LangSpec(name: "C", keywords: cKeywords, types: cTypes, constants: ["NULL", "true", "false"],
                      builtins: ["printf", "scanf", "malloc", "free", "calloc", "realloc", "strlen", "strcpy", "memcpy",
                                 "fopen", "fclose", "fprintf", "puts", "getchar", "exit"],
                      comments: [slashC, blockC], strings: [dq, sq], capsAreTypes: false, extra: [cDirectives])
        d["cpp"] = LangSpec(name: "C++", keywords: cppKeywords, types: cppTypes,
                        constants: ["true", "false", "nullptr", "NULL", "this"],
                        builtins: ["cout", "cin", "cerr", "endl", "printf", "std", "make_unique", "make_shared", "move"],
                        comments: [slashC, blockC], strings: [#"R"\((?:[^)]|\)(?!"))*\)""#, dq, sq], extra: [cDirectives])
        d["objective-c"] = LangSpec(name: "Objective-C",
                                keywords: cKeywords + ["@interface", "@implementation", "@end", "@property", "@synthesize",
                                                       "@protocol", "@class", "@selector", "@autoreleasepool", "self", "super"],
                                types: cTypes + ["id", "BOOL", "NSString", "NSInteger", "NSUInteger", "CGFloat", "instancetype"],
                                constants: ["YES", "NO", "nil", "Nil", "NULL", "true", "false"],
                                comments: [slashC, blockC], strings: [#"@"(?:[^"\\\n]|\\.)*""#, dq, sq],
                                capsAreTypes: true, extra: [cDirectives])
        d["csharp"] = LangSpec(name: "C#",
                           keywords: ["abstract", "as", "base", "break", "case", "catch", "checked", "class", "const",
                                      "continue", "default", "delegate", "do", "else", "enum", "event", "explicit", "extern",
                                      "finally", "fixed", "for", "foreach", "goto", "if", "implicit", "in", "interface",
                                      "internal", "is", "lock", "namespace", "new", "operator", "out", "override", "params",
                                      "private", "protected", "public", "readonly", "ref", "return", "sealed", "sizeof",
                                      "stackalloc", "static", "struct", "switch", "throw", "try", "typeof", "unchecked",
                                      "unsafe", "using", "virtual", "volatile", "while", "async", "await", "var", "record",
                                      "get", "set", "init", "where", "yield", "partial", "when", "with"],
                           types: ["bool", "byte", "char", "decimal", "double", "float", "int", "long", "object", "sbyte",
                                   "short", "string", "uint", "ulong", "ushort", "void", "dynamic", "nint", "nuint"],
                           constants: ["true", "false", "null", "this"],
                           builtins: ["Console", "Math", "List", "Dictionary", "Task", "String"],
                           comments: [slashC, blockC], strings: [#"@"(?:[^"]|"")*""#, #"\$"(?:[^"\\\n]|\\.)*""#, dq, sq],
                           capsAreTypes: true, extra: [(#"(?m)^\s*#\s*\w+[^\n]*"#, \.keyword), (#"\[[A-Z]\w*(?=[\](])"#, \.builtin)])
        d["java"] = LangSpec(name: "Java",
                         keywords: ["abstract", "assert", "break", "case", "catch", "class", "const", "continue", "default",
                                    "do", "else", "enum", "extends", "final", "finally", "for", "goto", "if", "implements",
                                    "import", "instanceof", "interface", "native", "new", "package", "private", "protected",
                                    "public", "return", "static", "strictfp", "super", "switch", "synchronized", "throw",
                                    "throws", "transient", "try", "volatile", "while", "var", "record", "sealed", "permits",
                                    "yield", "non-sealed"],
                         types: ["boolean", "byte", "char", "double", "float", "int", "long", "short", "void", "String"],
                         constants: ["true", "false", "null", "this"],
                         builtins: ["System", "Math", "List", "ArrayList", "Map", "HashMap", "Integer", "Scanner"],
                         comments: [slashC, blockC], strings: [tdq, dq, sq], capsAreTypes: true, extra: [decorators])
        d["kotlin"] = LangSpec(name: "Kotlin",
                           keywords: ["as", "break", "class", "continue", "do", "else", "for", "fun", "if", "in", "interface",
                                      "is", "object", "package", "return", "super", "throw", "try", "typealias", "val",
                                      "var", "when", "while", "by", "catch", "constructor", "finally", "get", "import",
                                      "init", "set", "where", "abstract", "data", "enum", "inner", "internal", "lateinit",
                                      "open", "override", "private", "protected", "public", "sealed", "suspend", "companion",
                                      "const", "inline", "operator", "out", "vararg"],
                           types: ["Int", "Long", "Short", "Byte", "Double", "Float", "Boolean", "Char", "String", "Unit",
                                   "Any", "Nothing", "List", "MutableList", "Map", "Array"],
                           constants: ["true", "false", "null", "this"],
                           builtins: ["println", "print", "listOf", "mutableListOf", "mapOf", "setOf", "readLine", "require"],
                           comments: [slashC, blockC], strings: [tdq, dq, sq], capsAreTypes: true, extra: [decorators])
        d["dart"] = LangSpec(name: "Dart",
                         keywords: ["abstract", "as", "assert", "async", "await", "break", "case", "catch", "class", "const",
                                    "continue", "default", "do", "else", "enum", "export", "extends", "extension", "external",
                                    "factory", "final", "finally", "for", "get", "if", "implements", "import", "in", "is",
                                    "late", "library", "mixin", "new", "on", "operator", "part", "required", "rethrow",
                                    "return", "set", "static", "super", "switch", "sync", "throw", "try", "typedef", "var",
                                    "while", "with", "yield"],
                         types: ["int", "double", "num", "bool", "String", "List", "Map", "Set", "void", "dynamic", "Future", "Stream"],
                         constants: ["true", "false", "null", "this"], builtins: ["print"],
                         comments: [slashC, blockC], strings: [tdq, tsq, dq, sq], capsAreTypes: true, extra: [decorators])
        d["go"] = LangSpec(name: "Go",
                       keywords: ["break", "case", "chan", "const", "continue", "default", "defer", "else", "fallthrough",
                                  "for", "func", "go", "goto", "if", "import", "interface", "map", "package", "range",
                                  "return", "select", "struct", "switch", "type", "var"],
                       types: ["bool", "byte", "complex64", "complex128", "error", "float32", "float64", "int", "int8",
                               "int16", "int32", "int64", "rune", "string", "uint", "uint8", "uint16", "uint32", "uint64",
                               "uintptr", "any"],
                       constants: ["true", "false", "nil", "iota"],
                       builtins: ["append", "cap", "close", "copy", "delete", "len", "make", "new", "panic", "print",
                                  "println", "recover", "fmt"],
                       comments: [slashC, blockC], strings: [bt, dq, sq])
        d["rust"] = LangSpec(name: "Rust",
                         keywords: ["as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum",
                                    "extern", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut",
                                    "pub", "ref", "return", "static", "struct", "super", "trait", "type", "unsafe", "use",
                                    "where", "while", "union"],
                         types: ["i8", "i16", "i32", "i64", "i128", "isize", "u8", "u16", "u32", "u64", "u128", "usize",
                                 "f32", "f64", "bool", "char", "str", "String", "Vec", "Option", "Result", "Box", "Self"],
                         constants: ["true", "false", "self", "None", "Some", "Ok", "Err"],
                         comments: [slashC, blockC], strings: [##"r#*"[\s\S]*?"#*"##, dq, #"'(?:[^'\\\n]|\\.)'"#],
                         capsAreTypes: true, extra: [(#"\b[a-z_]\w*!"#, \.function), (#"#!?\[[^\]\n]*\]"#, \.builtin)])
        d["swift"] = LangSpec(name: "Swift",
                          keywords: ["associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func",
                                     "import", "init", "inout", "internal", "let", "open", "operator", "private",
                                     "precedencegroup", "protocol", "public", "rethrows", "static", "struct", "subscript",
                                     "typealias", "var", "break", "case", "catch", "continue", "default", "defer", "do",
                                     "else", "fallthrough", "for", "guard", "if", "in", "repeat", "return", "throw",
                                     "switch", "where", "while", "as", "is", "try", "throws", "async", "await", "some",
                                     "any", "mutating", "nonmutating", "override", "final", "lazy", "weak", "unowned",
                                     "convenience", "required", "dynamic", "indirect", "actor", "nonisolated", "isolated",
                                     "get", "set", "willSet", "didSet", "consume", "borrowing", "consuming", "package", "macro"],
                          types: ["Int", "Int8", "Int16", "Int32", "Int64", "UInt", "UInt8", "UInt16", "UInt32", "UInt64",
                                  "Double", "Float", "CGFloat", "Bool", "String", "Character", "Array", "Dictionary",
                                  "Set", "Optional", "Any", "AnyObject", "Void", "Never", "Self", "Data", "URL", "Date"],
                          constants: ["true", "false", "nil", "self", "super"],
                          builtins: ["print", "debugPrint", "fatalError", "precondition", "assert", "min", "max", "abs",
                                     "zip", "stride", "readLine", "type"],
                          comments: [slashC, blockC], strings: [tdq, dq], capsAreTypes: true,
                          extra: [(#"@[A-Za-z_]\w*"#, \.builtin), (#"#(?:if|else|elseif|endif|available|selector|keyPath|file|line|function|Preview|warning|error)\b"#, \.keyword)])
        d["typescript"] = LangSpec(name: "TypeScript",
                               keywords: jsKeywords + ["interface", "type", "enum", "implements", "namespace", "declare",
                                                       "abstract", "readonly", "private", "protected", "public", "keyof",
                                                       "infer", "is", "asserts", "satisfies", "module", "override"],
                               types: ["string", "number", "boolean", "any", "unknown", "never", "void", "object", "symbol",
                                       "bigint", "Array", "Promise", "Record", "Partial", "Map", "Set"],
                               constants: ["true", "false", "null", "undefined", "NaN", "Infinity", "this"],
                               builtins: ["console", "document", "window", "Math", "JSON", "Object", "fetch", "setTimeout"],
                               comments: [slashC, blockC], strings: [bt, dq, sq], capsAreTypes: true, extra: [decorators])
        d["ruby"] = LangSpec(name: "Ruby",
                         keywords: ["alias", "and", "begin", "break", "case", "class", "def", "defined?", "do", "else",
                                    "elsif", "end", "ensure", "for", "if", "in", "module", "next", "not", "or", "redo",
                                    "rescue", "retry", "return", "super", "then", "undef", "unless", "until", "when",
                                    "while", "yield", "require", "require_relative", "include", "extend", "attr_accessor",
                                    "attr_reader", "attr_writer", "private", "protected", "public", "lambda", "proc"],
                         constants: ["true", "false", "nil", "self"],
                         builtins: ["puts", "print", "p", "gets", "raise", "loop", "each", "map"],
                         comments: [#"(?m)^=begin[\s\S]*?^=end"#, hashC], strings: [dq, sq, bt],
                         capsAreTypes: true, extra: [(#":[A-Za-z_]\w*[?!]?"#, \.constant), (#"@{1,2}[A-Za-z_]\w*"#, \.constant)])
        d["php"] = LangSpec(name: "PHP",
                        keywords: ["abstract", "and", "as", "break", "case", "catch", "class", "clone", "const", "continue",
                                   "declare", "default", "do", "echo", "else", "elseif", "empty", "enddeclare", "endfor",
                                   "endforeach", "endif", "endswitch", "endwhile", "extends", "final", "finally", "fn",
                                   "for", "foreach", "function", "global", "if", "implements", "include", "include_once",
                                   "instanceof", "insteadof", "interface", "isset", "list", "match", "namespace", "new",
                                   "or", "print", "private", "protected", "public", "readonly", "require", "require_once",
                                   "return", "static", "switch", "throw", "trait", "try", "unset", "use", "var", "while",
                                   "xor", "yield", "enum"],
                        types: ["int", "float", "string", "bool", "array", "object", "mixed", "void", "callable", "iterable"],
                        constants: ["true", "false", "null", "TRUE", "FALSE", "NULL"],
                        comments: [slashC, blockC, hashC], strings: [dq, sq],
                        capsAreTypes: true, extra: [dollarVars, (#"<\?php|\?>"#, \.keyword)])
        d["lua"] = LangSpec(name: "Lua",
                        keywords: ["and", "break", "do", "else", "elseif", "end", "for", "function", "goto", "if", "in",
                                   "local", "not", "or", "repeat", "return", "then", "until", "while"],
                        constants: ["true", "false", "nil", "self"],
                        builtins: ["print", "pairs", "ipairs", "type", "tostring", "tonumber", "require", "table",
                                   "string", "math", "io", "os", "error", "pcall", "setmetatable"],
                        comments: [#"--\[(=*)\[[\s\S]*?\]\1\]"#, dashC], strings: [#"\[(=*)\[[\s\S]*?\]\1\]"#, dq, sq])
        d["zig"] = LangSpec(name: "Zig",
                        keywords: ["addrspace", "align", "allowzero", "and", "asm", "break", "callconv", "catch", "comptime", "const", "continue",
                                   "defer", "else", "enum", "errdefer", "error", "export", "extern", "fn", "for", "if", "inline",
                                   "noalias", "noinline", "nosuspend", "opaque", "or", "orelse", "packed", "pub", "resume", "return",
                                   "linksection", "struct", "suspend", "switch", "test", "threadlocal", "try", "union", "unreachable",
                                   "var", "volatile", "while"],
                        types: ["bool", "void", "noreturn", "type", "anyerror", "anyopaque", "anytype", "comptime_int", "comptime_float",
                                "isize", "usize", "u8", "i8", "u16", "i16", "u32", "i32", "u64", "i64", "u128", "i128", "f16", "f32", "f64", "f80", "f128"],
                        constants: ["true", "false", "null", "undefined"],
                        comments: [slashC], strings: [#"(?m)\\\\.*$"#, dq, sq],
                        extra: [(#"@[A-Za-z_]\w*"#, \.keyword)])
        d["perl"] = LangSpec(name: "Perl",
                         keywords: ["my", "our", "local", "sub", "if", "elsif", "else", "unless", "while", "until", "for",
                                    "foreach", "last", "next", "redo", "return", "use", "no", "package", "require", "do",
                                    "eval", "and", "or", "not", "print", "say", "die", "warn"],
                         comments: [#"(?m)^=\w+[\s\S]*?^=cut"#, hashC], strings: [dq, sq],
                         extra: [(#"[$@%][A-Za-z_]\w*"#, \.constant)])
        d["r"] = LangSpec(name: "R",
                      keywords: ["if", "else", "repeat", "while", "function", "for", "in", "next", "break", "return",
                                 "library", "require", "source"],
                      constants: ["TRUE", "FALSE", "NULL", "NA", "NaN", "Inf", "T", "F"],
                      builtins: ["print", "c", "list", "data.frame", "vector", "matrix", "paste", "cat", "sum", "mean",
                                 "length", "seq", "rep", "plot", "summary", "apply", "sapply", "lapply"],
                      comments: [hashC], strings: [dq, sq], extra: [(#"<<?-|->>?"#, \.keyword)])
        d["julia"] = LangSpec(name: "Julia",
                          keywords: ["abstract", "baremodule", "begin", "break", "catch", "const", "continue", "do", "else",
                                     "elseif", "end", "export", "finally", "for", "function", "global", "if", "import",
                                     "in", "let", "local", "macro", "module", "mutable", "primitive", "quote", "return",
                                     "struct", "try", "type", "using", "where", "while"],
                          types: ["Int", "Int64", "Float64", "String", "Bool", "Vector", "Matrix", "Array", "Dict", "Any"],
                          constants: ["true", "false", "nothing", "missing", "NaN", "Inf"],
                          builtins: ["println", "print", "length", "push!", "map", "collect"],
                          comments: [#"#=[\s\S]*?=#"#, hashC], strings: [tdq, dq], capsAreTypes: true,
                          extra: [(#"@[A-Za-z_]\w*"#, \.builtin)])
        d["vb"] = LangSpec(name: "Visual Basic",
                       keywords: ["AddHandler", "And", "AndAlso", "As", "ByRef", "ByVal", "Call", "Case", "Catch", "Class",
                                  "Const", "Dim", "Do", "Each", "Else", "ElseIf", "End", "Enum", "Exit", "For", "Function",
                                  "Get", "Handles", "If", "Imports", "In", "Inherits", "Interface", "Is", "Loop", "Me",
                                  "Module", "Namespace", "New", "Next", "Not", "Of", "Or", "OrElse", "Private", "Property",
                                  "Protected", "Public", "ReDim", "Return", "Select", "Set", "Shared", "Step", "Structure",
                                  "Sub", "Then", "Throw", "To", "Try", "Until", "Using", "While", "With"],
                       types: ["Boolean", "Byte", "Char", "Date", "Decimal", "Double", "Integer", "Long", "Object", "Short",
                               "Single", "String"],
                       constants: ["True", "False", "Nothing"], comments: [#"'[^\n]*"#, #"(?i)\bREM\b[^\n]*"#],
                       strings: [#""(?:[^"\n]|"")*""#], caseInsensitive: true)
        d["fsharp"] = LangSpec(name: "F#",
                           keywords: ["let", "rec", "in", "fun", "function", "match", "with", "if", "then", "else", "elif",
                                      "for", "to", "do", "done", "while", "type", "of", "module", "open", "namespace",
                                      "mutable", "member", "interface", "abstract", "override", "new", "yield", "return",
                                      "async", "use", "and", "or", "not", "when", "as", "begin", "end", "inherit", "val"],
                           types: ["int", "float", "string", "bool", "char", "unit", "list", "array", "seq", "option"],
                           constants: ["true", "false", "null", "None", "Some"], builtins: ["printfn", "printf", "sprintf"],
                           comments: [#"\(\*[\s\S]*?\*\)"#, slashC], strings: [tdq, dq], capsAreTypes: true)
        d["scala"] = LangSpec(name: "Scala",
                          keywords: ["abstract", "case", "catch", "class", "def", "do", "else", "extends", "final",
                                     "finally", "for", "forSome", "if", "implicit", "import", "lazy", "match", "new",
                                     "object", "override", "package", "private", "protected", "return", "sealed", "super",
                                     "throw", "trait", "try", "type", "val", "var", "while", "with", "yield", "given",
                                     "using", "enum", "then", "end", "export", "extension"],
                          types: ["Int", "Long", "Double", "Float", "Boolean", "Char", "String", "Unit", "Any", "List", "Map", "Option"],
                          constants: ["true", "false", "null", "this", "None", "Some"], builtins: ["println", "print"],
                          comments: [slashC, blockC], strings: [tdq, dq, sq], capsAreTypes: true, extra: [decorators])
        d["haskell"] = LangSpec(name: "Haskell",
                            keywords: ["case", "class", "data", "default", "deriving", "do", "else", "if", "import", "in",
                                       "infix", "infixl", "infixr", "instance", "let", "module", "newtype", "of", "then",
                                       "type", "where", "qualified", "as", "hiding", "forall"],
                            constants: ["True", "False", "Nothing", "Just"],
                            builtins: ["putStrLn", "print", "map", "filter", "foldr", "foldl", "show", "read", "return"],
                            comments: [#"\{-[\s\S]*?-\}"#, dashC], strings: [dq, #"'(?:[^'\\\n]|\\.)'"#], capsAreTypes: true)
        d["elixir"] = LangSpec(name: "Elixir",
                           keywords: ["def", "defp", "defmodule", "defstruct", "defmacro", "defprotocol", "defimpl", "do",
                                      "end", "fn", "if", "else", "unless", "case", "cond", "with", "for", "receive", "try",
                                      "catch", "rescue", "after", "raise", "import", "alias", "require", "use", "when",
                                      "and", "or", "not", "in"],
                           constants: ["true", "false", "nil"], builtins: ["IO", "Enum", "Map", "List", "String"],
                           comments: [hashC], strings: [tdq, dq, sq], capsAreTypes: true,
                           extra: [(#":[A-Za-z_]\w*[?!]?"#, \.constant), (#"@[A-Za-z_]\w*"#, \.builtin)])
        d["erlang"] = LangSpec(name: "Erlang",
                           keywords: ["after", "and", "andalso", "band", "begin", "bnot", "bor", "bsl", "bsr", "bxor", "case",
                                      "catch", "cond", "div", "end", "fun", "if", "let", "not", "of", "or", "orelse",
                                      "receive", "rem", "try", "when", "xor"],
                           constants: ["true", "false", "undefined"],
                           comments: [#"%[^\n]*"#], strings: [dq], capsAreTypes: true,
                           extra: [(#"(?m)^-\w+"#, \.keyword), (#"\?[A-Za-z_]\w*"#, \.constant)])
        d["clojure"] = LangSpec(name: "Clojure",
                            keywords: ["def", "defn", "defn-", "defmacro", "defprotocol", "defrecord", "deftype", "fn",
                                       "let", "if", "if-not", "when", "when-not", "cond", "case", "do", "loop", "recur",
                                       "ns", "require", "import", "try", "catch", "finally", "throw", "quote", "and", "or", "not"],
                            constants: ["true", "false", "nil"],
                            builtins: ["println", "map", "filter", "reduce", "first", "rest", "cons", "conj", "assoc", "get", "str"],
                            comments: [#";[^\n]*"#], strings: [dq], calls: false,
                            extra: [(#":[\w\-.*+!?/]+"#, \.constant), (#"(?<=\()[\w\-.*+!?/<>=]+"#, \.function)])
        d["asm"] = LangSpec(name: "Assembly",
                        keywords: ["mov", "add", "sub", "mul", "div", "imul", "idiv", "inc", "dec", "push", "pop", "call",
                                   "ret", "jmp", "je", "jne", "jz", "jnz", "jg", "jge", "jl", "jle", "cmp", "test", "and",
                                   "or", "xor", "not", "shl", "shr", "lea", "nop", "int", "syscall", "ldr", "str", "bl",
                                   "b", "beq", "bne", "cbz", "cbnz", "section", "global", "extern", "db", "dw", "dd", "dq"],
                        types: ["eax", "ebx", "ecx", "edx", "esi", "edi", "esp", "ebp", "rax", "rbx", "rcx", "rdx", "rsi",
                                "rdi", "rsp", "rbp", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15", "sp", "lr", "pc"],
                        comments: [#";[^\n]*"#, #"(?m)^\s*#[^\n]*"#, slashC], strings: [dq, sq], caseInsensitive: true, calls: false,
                        extra: [(#"(?m)^\s*[\w.]+:"#, \.function), (#"(?m)^\s*\.\w+"#, \.keyword)])
        d["fortran"] = LangSpec(name: "Fortran",
                            keywords: ["program", "end", "module", "use", "implicit", "none", "integer", "real", "double",
                                       "precision", "complex", "logical", "character", "parameter", "dimension", "allocatable",
                                       "intent", "in", "out", "inout", "subroutine", "function", "call", "return", "if",
                                       "then", "else", "elseif", "endif", "do", "enddo", "while", "select", "case", "contains",
                                       "print", "write", "read", "stop", "type", "allocate", "deallocate", "result", "pure",
                                       "recursive", "interface", "cycle", "exit"],
                            constants: [".true.", ".false."],
                            comments: [#"![^\n]*"#, #"(?m)^[cC*][^\n]*"#], strings: [dq, sq], caseInsensitive: true)
        d["cobol"] = LangSpec(name: "COBOL",
                          keywords: ["IDENTIFICATION", "DIVISION", "PROGRAM-ID", "ENVIRONMENT", "DATA", "WORKING-STORAGE",
                                     "SECTION", "PROCEDURE", "PIC", "PICTURE", "VALUE", "MOVE", "TO", "DISPLAY", "ACCEPT",
                                     "ADD", "SUBTRACT", "MULTIPLY", "DIVIDE", "COMPUTE", "IF", "ELSE", "END-IF", "PERFORM",
                                     "UNTIL", "VARYING", "STOP", "RUN", "GOBACK", "FILE", "FD", "OPEN", "CLOSE", "READ",
                                     "WRITE", "EVALUATE", "WHEN", "END-EVALUATE", "CALL", "USING", "GIVING"],
                          comments: [#"(?m)^.{6}\*[^\n]*"#, #"\*>[^\n]*"#], strings: [dq, sq], caseInsensitive: true, calls: false)
        d["solidity"] = LangSpec(name: "Solidity",
                             keywords: ["pragma", "solidity", "contract", "interface", "library", "function", "modifier",
                                        "event", "struct", "enum", "mapping", "public", "private", "internal", "external",
                                        "view", "pure", "payable", "returns", "return", "if", "else", "for", "while",
                                        "require", "emit", "import", "is", "memory", "storage", "calldata", "constructor",
                                        "override", "virtual", "using", "revert", "assert", "unchecked"],
                             types: ["address", "bool", "string", "bytes", "uint", "int", "uint256", "int256", "bytes32", "uint8"],
                             constants: ["true", "false", "msg", "block", "this"],
                             comments: [slashC, blockC], strings: [dq, sq], capsAreTypes: true)
        d["groovy"] = LangSpec(name: "Groovy",
                           keywords: ["def", "class", "interface", "enum", "if", "else", "for", "while", "return", "import",
                                      "package", "new", "try", "catch", "finally", "throw", "switch", "case", "default",
                                      "in", "as", "static", "final", "public", "private", "protected", "pipeline", "stage",
                                      "stages", "steps", "agent", "node", "sh"],
                           constants: ["true", "false", "null", "this"], builtins: ["println", "print"],
                           comments: [slashC, blockC], strings: [tdq, tsq, dq, sq], capsAreTypes: true, extra: [decorators])
        d["shellscript"] = LangSpec(name: "Shell Script",
                                keywords: ["if", "then", "else", "elif", "fi", "for", "while", "until", "do", "done", "case",
                                           "esac", "in", "function", "return", "local", "export", "readonly", "declare",
                                           "set", "unset", "shift", "source", "exit", "break", "continue", "select", "end"],
                                builtins: ["echo", "printf", "cd", "ls", "pwd", "cat", "grep", "sed", "awk", "test", "read",
                                           "mkdir", "rm", "cp", "mv", "chmod", "eval", "exec", "trap", "alias"],
                                comments: [hashC], strings: [dq, #"'[^']*'"#, bt], calls: false, extra: [dollarVars])
        d["powershell"] = LangSpec(name: "PowerShell",
                               keywords: ["begin", "break", "catch", "class", "continue", "data", "do", "dynamicparam",
                                          "else", "elseif", "end", "exit", "filter", "finally", "for", "foreach", "from",
                                          "function", "if", "in", "param", "process", "return", "switch", "throw", "trap",
                                          "try", "until", "using", "var", "while", "-eq", "-ne", "-gt", "-lt", "-ge", "-le",
                                          "-and", "-or", "-not", "-like", "-match"],
                               constants: ["$true", "$false", "$null"],
                               comments: [#"<#[\s\S]*?#>"#, hashC], strings: [#"@"[\s\S]*?"@"#, dq, sq], caseInsensitive: true,
                               extra: [dollarVars, (#"\b[A-Z][a-z]+-[A-Z]\w+"#, \.function)])
        d["bat"] = LangSpec(name: "Batch",
                        keywords: ["echo", "set", "if", "else", "for", "in", "do", "goto", "call", "exit", "not", "exist",
                                   "defined", "errorlevel", "setlocal", "endlocal", "pause", "cls", "cd", "copy", "del",
                                   "md", "rd", "start", "shift", "equ", "neq", "lss", "leq", "gtr", "geq", "off", "on"],
                        comments: [#"(?im)^\s*(?:@?rem\b|::)[^\n]*"#], strings: [dq], caseInsensitive: true, calls: false,
                        extra: [(#"%[\w~]+%|%%\w|%\d"#, \.constant), (#"(?m)^\s*:[A-Za-z_]\w*"#, \.function)])
        d["makefile"] = LangSpec(name: "Makefile",
                             keywords: ["include", "ifeq", "ifneq", "ifdef", "ifndef", "else", "endif", "define", "endef",
                                        "export", "override", "vpath", ".PHONY"],
                             comments: [hashC], strings: [], calls: false,
                             extra: [(#"(?m)^[^\s:#=][^:#=\n]*(?=:(?!=))"#, \.function),
                                     (#"\$\([^)\n]*\)|\$\{[^}\n]*\}|\$[@<^?*%]"#, \.constant),
                                     (#"(?m)^\s*[A-Za-z_][\w.]*\s*(?=[:+?]?=)"#, \.builtin)])
        d["cmake"] = LangSpec(name: "CMake",
                          keywords: ["cmake_minimum_required", "project", "add_executable", "add_library", "target_link_libraries",
                                     "target_include_directories", "include_directories", "set", "if", "else", "elseif",
                                     "endif", "foreach", "endforeach", "function", "endfunction", "find_package", "option",
                                     "message", "install", "add_subdirectory", "list", "include"],
                          comments: [hashC], strings: [dq], caseInsensitive: true, extra: [(#"\$\{[^}\n]*\}"#, \.constant)])
        d["dockerfile"] = LangSpec(name: "Dockerfile",
                               keywords: ["FROM", "RUN", "CMD", "LABEL", "MAINTAINER", "EXPOSE", "ENV", "ADD", "COPY",
                                          "ENTRYPOINT", "VOLUME", "USER", "WORKDIR", "ARG", "ONBUILD", "STOPSIGNAL",
                                          "HEALTHCHECK", "SHELL", "AS"],
                               comments: [#"(?m)^\s*#[^\n]*"#], strings: [dq, sq], caseInsensitive: true, calls: false,
                               extra: [dollarVars])
        d["hcl"] = LangSpec(name: "Terraform",
                        keywords: ["resource", "data", "variable", "output", "provider", "module", "locals", "terraform",
                                   "for_each", "count", "depends_on", "for", "in", "if", "dynamic", "content"],
                        constants: ["true", "false", "null"],
                        comments: [hashC, slashC, blockC], strings: [#"<<-?\s*(\w+)[\s\S]*?^\s*\1"#, dq],
                        extra: [(#"(?m)^\s*[\w-]+(?=\s*=)"#, \.builtin), (#"\$\{[^}\n]*\}"#, \.constant)])
        d["yaml"] = LangSpec(name: "YAML",
                         constants: ["true", "false", "null", "yes", "no", "on", "off", "True", "False", "Null", "~"],
                         comments: [#"(?<=^|\s)#[^\n]*"#], strings: [dq, sq], calls: false,
                         extra: [(#"(?m)^[ \t-]*[^\s#:'"\-][^:#\n]*?(?=\s*:(?:\s|$))"#, \.builtin),
                                 (#"[&*][\w-]+"#, \.constant), (#"(?m)^---|^\.\.\."#, \.keyword), (#"!![\w]+|![\w]+"#, \.keyword)])
        d["toml"] = LangSpec(name: "TOML", constants: ["true", "false"],
                         comments: [hashC], strings: [tdq, tsq, dq, sq], calls: false,
                         extra: [(#"(?m)^\s*\[\[?[^\]\n]+\]\]?"#, \.keyword), (#"(?m)^\s*[\w.\-"']+(?=\s*=)"#, \.builtin),
                                 (#"\b\d{4}-\d{2}-\d{2}(?:[T ][\d:.]+(?:Z|[+-]\d{2}:\d{2})?)?"#, \.number)])
        d["ini"] = LangSpec(name: "Ini", constants: ["true", "false", "yes", "no", "on", "off"],
                        comments: [#"(?m)^\s*[;#][^\n]*"#], strings: [dq, sq], calls: false,
                        extra: [(#"(?m)^\s*\[[^\]\n]+\]"#, \.keyword), (#"(?m)^\s*[^=:\s\[;#][^=:\n]*?(?=\s*[=:])"#, \.builtin),
                                (#"\$\{?[A-Za-z_]\w*\}?"#, \.constant)])
        d["properties"] = LangSpec(name: "Properties", comments: [#"(?m)^\s*[#!][^\n]*"#], calls: false,
                               extra: [(#"(?m)^\s*[^=:\s#!][^=:\n]*?(?=\s*[=:])"#, \.builtin)])
        d["ignore"] = LangSpec(name: "Ignore", comments: [#"(?m)^\s*#[^\n]*"#], calls: false,
                           extra: [(#"(?m)^!"#, \.keyword), (#"\*\*?|\?"#, \.constant)])
        d["pip-requirements"] = LangSpec(name: "Pip Requirements", comments: [hashC], calls: false,
                                     extra: [(#"(?m)^\s*[A-Za-z0-9_.\-\[\]]+"#, \.builtin), (#"[=<>!~]=?|==="#, \.keyword),
                                             (#"(?m)^\s*-[\w-]+"#, \.keyword)])
        d["markdown"] = LangSpec(name: "Markdown", comments: [#"<!--[\s\S]*?-->"#],
                             strings: [#"(?m)^\s*```[\s\S]*?^\s*```"#, #"`[^`\n]+`"#], calls: false,
                             extra: [(#"(?m)^#{1,6}\s[^\n]*"#, \.keyword), (#"(?m)^\s*(?:[-*+]|\d+[.)])\s"#, \.keyword),
                                     (#"\*\*[^*\n]+\*\*|__[^_\n]+__"#, \.constant), (#"(?<![*\w])\*[^*\n]+\*(?!\*)"#, \.builtin),
                                     (#"!?\[[^\]\n]*\]\([^)\n]*\)"#, \.function), (#"(?m)^>[^\n]*"#, \.comment),
                                     (#"(?m)^(?:-{3,}|\*{3,}|_{3,})\s*$"#, \.keyword)])
        d["latex"] = LangSpec(name: "LaTeX", comments: [#"(?<!\\)%[^\n]*"#],
                          strings: [#"\$\$[\s\S]*?\$\$"#, #"(?<!\\)\$[^$\n]*\$"#], calls: false,
                          extra: [(#"\\[A-Za-z@]+\*?"#, \.keyword), (#"(?<=\\begin\{|\\end\{)[^}\n]+"#, \.className),
                                  (#"[{}\[\]]"#, \.builtin)])
        d["bibtex"] = LangSpec(name: "BibTeX", comments: [#"(?m)^\s*%[^\n]*"#], strings: [dq], calls: false,
                           extra: [(#"@\w+"#, \.keyword), (#"(?m)^\s*\w+(?=\s*=)"#, \.builtin)])
        d["restructuredtext"] = LangSpec(name: "reStructuredText", comments: [#"(?m)^\.\. [^\n]*"#], strings: [#"``[^`\n]+``"#], calls: false,
                                     extra: [(#"(?m)^[=\-~^"'`#*+]{3,}\s*$"#, \.keyword), (#":\w+:`[^`\n]*`"#, \.function),
                                             (#"\*\*[^*\n]+\*\*"#, \.constant)])
        d["asciidoc"] = LangSpec(name: "AsciiDoc", comments: [#"(?m)^//[^\n]*"#], strings: [#"`[^`\n]+`"#], calls: false,
                             extra: [(#"(?m)^=+\s[^\n]*"#, \.keyword), (#"\*[^*\n]+\*"#, \.constant), (#"(?m)^\[[^\]\n]*\]"#, \.builtin)])
        d["diff"] = LangSpec(name: "Diff", calls: false,
                         extra: [(#"(?m)^(?:diff|index|---|\+\+\+)[^\n]*"#, \.keyword), (#"(?m)^@@[^\n]*"#, \.function),
                                 (#"(?m)^\+[^\n]*"#, \.string), (#"(?m)^-[^\n]*"#, \.number)])
        d["log"] = LangSpec(name: "Log", strings: [dq], calls: false,
                        extra: [(#"\b\d{4}-\d{2}-\d{2}[T ][\d:.,]+\b|\b\d{2}:\d{2}:\d{2}\b"#, \.number),
                                (#"(?i)\b(?:error|fail(?:ed|ure)?|fatal|exception|critical)\b"#, \.keyword),
                                (#"(?i)\b(?:warn(?:ing)?)\b"#, \.function), (#"(?i)\b(?:info|debug|trace|ok|success)\b"#, \.builtin)])
        d["graphql"] = LangSpec(name: "GraphQL",
                            keywords: ["query", "mutation", "subscription", "fragment", "on", "type", "interface", "union",
                                       "enum", "input", "scalar", "schema", "extend", "implements", "directive"],
                            types: ["Int", "Float", "String", "Boolean", "ID"], constants: ["true", "false", "null"],
                            comments: [hashC], strings: [tdq, dq], calls: false,
                            extra: [(#"\$\w+"#, \.constant), (#"@\w+"#, \.builtin)])
        d["proto3"] = LangSpec(name: "Protocol Buffers",
                           keywords: ["syntax", "package", "import", "option", "message", "enum", "service", "rpc", "returns",
                                      "repeated", "optional", "required", "oneof", "map", "reserved", "extend", "stream"],
                           types: ["double", "float", "int32", "int64", "uint32", "uint64", "sint32", "sint64", "fixed32",
                                   "fixed64", "bool", "string", "bytes"],
                           constants: ["true", "false"], comments: [slashC, blockC], strings: [dq, sq], capsAreTypes: true)
        d["prisma"] = LangSpec(name: "Prisma",
                           keywords: ["model", "enum", "datasource", "generator", "type", "view"],
                           types: ["String", "Int", "BigInt", "Float", "Decimal", "Boolean", "DateTime", "Json", "Bytes"],
                           constants: ["true", "false"], comments: [slashC], strings: [dq],
                           extra: [(#"@@?\w+(?:\.\w+)?"#, \.builtin)])
        d["wat"] = LangSpec(name: "WebAssembly Text",
                        keywords: ["module", "func", "param", "result", "local", "global", "export", "import", "memory",
                                   "table", "elem", "data", "type", "call", "block", "loop", "if", "then", "else", "end",
                                   "br", "br_if", "return", "mut", "start"],
                        types: ["i32", "i64", "f32", "f64", "v128", "funcref", "externref"],
                        comments: [#"\(;[\s\S]*?;\)"#, #";;[^\n]*"#], strings: [dq], calls: false,
                        extra: [(#"\$[\w.]+"#, \.constant), (#"\b[if](?:32|64)\.\w+"#, \.function)])
        d["pug"] = LangSpec(name: "Pug", keywords: ["if", "else", "each", "in", "case", "when", "default", "include", "extends",
                                                "block", "mixin", "doctype"],
                        comments: [#"//-?[^\n]*"#], strings: [dq, sq], calls: false,
                        extra: [(#"(?m)^\s*[a-z][\w-]*"#, \.constant), (#"[.#][\w-]+"#, \.builtin)])
        d["handlebars"] = LangSpec(name: "Handlebars", comments: [#"\{\{!--[\s\S]*?--\}\}"#, #"<!--[\s\S]*?-->"#],
                               strings: [dq, sq], calls: false,
                               extra: [(#"\{\{[#/^]?\s*[\w.]+"#, \.keyword), (#"</?[A-Za-z][\w-]*"#, \.constant)])
        d["go.mod"] = LangSpec(name: "Go Module File", keywords: ["module", "go", "require", "replace", "exclude", "retract", "toolchain"],
                           comments: [slashC], strings: [dq], calls: false, extra: [(#"\bv\d+\.\d+\.\d+[\w.\-+]*"#, \.number)])
        d["jsonl"] = LangSpec(name: "JSON Lines", constants: ["true", "false", "null"], strings: [dq], calls: false,
                          extra: [(#""(?:[^"\\\n]|\\.)*"(?=\s*:)"#, \.builtin)])
        d["csv"] = LangSpec(name: "CSV", strings: [dq], calls: false, extra: [(#","#, \.keyword)])
        d["tsv"] = LangSpec(name: "TSV", calls: false, extra: [(#"\t"#, \.keyword)])
        d["obj"] = LangSpec(name: "Wavefront OBJ", comments: [hashC], calls: false,
                        extra: [(#"(?m)^\s*(?:v|vt|vn|vp|f|l|o|g|s|usemtl|mtllib|newmtl|Ka|Kd|Ks|Ns|d|Tr|illum|map_\w+)\b"#, \.keyword)])
        d["pbxproj"] = LangSpec(name: "Xcode Project", comments: [blockC, slashC], strings: [dq], calls: false,
                            extra: [(#"\b[0-9A-F]{24}\b"#, \.number), (#"\b[A-Za-z_]\w*(?=\s*=)"#, \.builtin)])
        return d
    }

    // the languages that have their own colors elsewhere (only the name is here)
    static let builtinNames: [String: String] = [
        "python": "Python", "html": "HTML", "xml": "XML", "css": "CSS", "scss": "SCSS", "less": "Less", "sass": "Sass",
        "javascript": "JavaScript", "javascriptreact": "JavaScript JSX", "json": "JSON", "jsonc": "JSON with Comments",
        "sql": "SQL", "plaintext": "Plain Text", "vue": "Vue", "svelte": "Svelte", "astro": "Astro", "svg": "SVG",
        "typescriptreact": "TypeScript JSX", "ipynb": "Jupyter", "binary": "Binary", "pdf": "PDF",
        "image": "Image", "audio": "Audio", "video": "Video", "font": "Font", "archive": "Archive",
    ]

    static func name(_ id: String) -> String { builtinNames[id] ?? specs[id]?.name ?? id }
}

// MARK: - The colors of the languages described in LanguageCatalog

enum GenericSyntax {
    typealias Rule = (NSRegularExpression, KeyPath<SyntaxTheme, UInt32>)
    struct Compiled {
        let rules: [Rule]
        let stringsComments: NSRegularExpression?     // group 1 = comment, group 2 = string
    }
    private static var cache: [String: Compiled] = [:]
    private static let lock = NSLock()

    private static func words(_ list: [String], _ ci: Bool) -> String? {
        let w = list.filter { !$0.isEmpty }
        guard !w.isEmpty else { return nil }
        let alt = w.sorted { $0.count > $1.count }.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
        // a word with symbols at its ends (@end, push!, -eq, .true.) can't use \b on that side
        let pre = #"(?<![\w$@.\-])"#, post = #"(?![\w!?])"#
        return (ci ? "(?i)" : "") + pre + "(?:" + alt + ")" + post
    }

    static func compiled(_ id: String) -> Compiled? {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[id] { return c }
        guard let s = LanguageCatalog.specs[id] else { return nil }
        func rx(_ p: String) -> NSRegularExpression? {
            try? NSRegularExpression(pattern: p, options: [.anchorsMatchLines])
        }
        var rules: [Rule] = []
        if let r = rx(#"\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?[fFlLuUnN]*\b|\b0[xX][0-9a-fA-F_]+\b|\b0[bB][01_]+\b"#) { rules.append((r, \.number)) }
        if s.calls, let r = rx(#"\b[A-Za-z_][\w]*(?=\s*\()"#) { rules.append((r, \.function)) }
        if s.capsAreTypes, let r = rx(#"\b[A-Z][A-Za-z0-9_]*\b"#) { rules.append((r, \.className)) }
        for (list, key) in [(s.types, \SyntaxTheme.builtin), (s.builtins, \SyntaxTheme.builtin),
                            (s.constants, \SyntaxTheme.constant), (s.keywords, \SyntaxTheme.keyword)] {
            if let p = words(list, s.caseInsensitive), let r = rx(p) { rules.append((r, key)) }
        }
        for (p, key) in s.extra { if let r = rx(p) { rules.append((r, key)) } }
        var sc: NSRegularExpression?
        if !s.comments.isEmpty || !s.strings.isEmpty {
            let c = s.comments.isEmpty ? "(?!)" : s.comments.joined(separator: "|")
            let st = s.strings.isEmpty ? "(?!)" : s.strings.joined(separator: "|")
            sc = rx("(" + c + ")|(" + st + ")")
        }
        let out = Compiled(rules: rules, stringsComments: sc)
        cache[id] = out
        return out
    }

    // Colors the range (the base color is already set). Comments and strings are searched in a slightly larger
    // range so that one that starts above the edited lines is still recognized.
    static func apply(_ id: String, to storage: NSTextStorage, in range: NSRange, theme: SyntaxTheme) -> Bool {
        guard let c = compiled(id) else { return false }
        let s = storage.string
        for (re, key) in c.rules {
            let color = UIColor(hex: theme[keyPath: key])
            re.enumerateMatches(in: s, range: range) { m, _, _ in
                if let mr = m?.range, mr.length > 0 { storage.addAttribute(.foregroundColor, value: color, range: mr) }
            }
        }
        if let sc = c.stringsComments {
            let com = UIColor(hex: theme.comment), str = UIColor(hex: theme.string)
            let all = NSRange(location: 0, length: storage.length)
            // multi-line comments/strings: look from up to 4000 characters before the edited lines
            let start = max(0, range.location - 4000)
            let wide = NSIntersectionRange(NSRange(location: start, length: NSMaxRange(range) - start), all)
            sc.enumerateMatches(in: s, range: wide) { m, _, _ in
                guard let m = m else { return }
                let isComment = m.range(at: 1).location != NSNotFound
                let part = NSIntersectionRange(m.range, range)
                if part.length > 0 { storage.addAttribute(.foregroundColor, value: isComment ? com : str, range: part) }
            }
        }
        return true
    }
}
