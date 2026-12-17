#!/usr/bin/env python3
# Computer use coverage: lists the controls of Idle Pro that Claude can't see (no agent id).
#   python3 tools/agent_coverage.py idle-pro.swiftpm      → list + exit code 1 if something is missing
#   --json                                                → machine-readable output
# A control is covered when its modifier chain has .agentControl / .agentField / .agentMenu / .agentToggle /
# .agentWindow / .agentSash, or when it is inside a component that registers itself (ActionButton, VSButton…).
# To mark a deliberate exception, write  // agent: skip <reason>  on the line of the control or the line above.
import sys, os, glob, json
import tree_sitter_swift as tss, tree_sitter as ts

CONTROLS = {"Button", "Toggle", "TextField", "SecureField", "Picker", "Stepper", "Slider",
            "ColorPicker", "DatePicker", "Menu", "Link", "TextEditor"}
TAP_MODIFIERS = {"onTapGesture", "onLongPressGesture"}
# components that register themselves with the computer use (their inner Button is theirs)
SELF_REGISTERING = {"ActionButton", "VSButton", "MenuRow", "ActivityItem", "StatusItem", "EditorTab",
                    "SectionHeader", "MenuButton", "MenuLayer", "Sash", "AgentStopBar", "AgentAnchorView"}
# deliberate exceptions (Claude must not use them, or it reaches them another way)
SKIP_FILES = {
    "AppMenus.swift": "iPadOS menu bar: Claude uses press_shortcut / run_command",
    "LaunchGuard.swift": "launch screen and safe start, before the app (and the connector) exist",
}
SKIP_TYPES = {
    "ExtraMenus": "iPadOS menu bar: Claude uses press_shortcut / run_command",
    "ConnectorView": "Claude's own connection: only the user (Claude never changes its own access)",
    "BridgeSetupView": "the AI's own bridge and Cloudflare token: only the user",
    "AgentAccessPicker": "Claude's access level: only the user",
    "RemoteQuestionOverlay": "SSH passwords and host keys: only the user",
}
SYSTEM_CONTAINERS = {"alert", "confirmationDialog", "contextMenu", "swipeActions"}
AGENT = ("agentControl", "agentField", "agentMenu", "agentToggle", "agentWindow", "agentSash", "vsContextMenu")

parser = ts.Parser(ts.Language(tss.language()))

def text(src, n):
    return src[n.start_byte:n.end_byte].decode("utf8", "replace")

def callee_name(src, call):
    f = call.children[0] if call.children else None
    if f is not None and f.type == "simple_identifier":
        return text(src, f)
    return None

def suffix_name(src, nav):
    # navigation_expression: <target> . <name>
    for c in nav.children:
        if c.type == "navigation_suffix":
            for d in c.children:
                if d.type == "simple_identifier":
                    return text(src, d)
    return None

def chain_modifiers(src, node):
    # the modifiers applied to this view: walk up while we stay in the same expression chain
    names = []
    n = node
    while n.parent is not None and n.parent.type in ("navigation_expression", "call_expression", "call_suffix",
                                                     "value_arguments", "value_argument", "parenthesized_expression",
                                                     "ternary_expression", "prefix_expression", "as_expression"):
        p = n.parent
        if p.type == "navigation_expression" and p.children and p.children[0] == n:
            s = suffix_name(src, p)
            if s: names.append(s)
        elif p.type in ("value_arguments", "value_argument"):
            break       # we are an argument of something else: stop
        n = p
    return names

def enclosing_types(src, node):
    out = []
    n = node.parent
    while n is not None:
        if n.type in ("class_declaration", "struct_declaration"):
            for c in n.children:
                if c.type == "type_identifier":
                    out.append(text(src, c)); break
        if n.type == "function_declaration":
            for c in n.children:
                if c.type == "simple_identifier":
                    out.append("func " + text(src, c)); break
        n = n.parent
    return out

def inside_system_container(src, node):
    # buttons of .alert / .confirmationDialog (only the user, by design) and of .contextMenu (an .agentMenu lists them)
    n = node.parent
    while n is not None:
        if n.type == "call_expression" and n.children and n.children[0].type == "navigation_expression":
            if suffix_name(src, n.children[0]) in SYSTEM_CONTAINERS:
                return True
        n = n.parent
    return False

def inside_agent_menu(src, node):
    # a Button inside Menu { … } whose Menu has .agentMenu: Claude opens the menu and picks the item there
    n = node.parent
    while n is not None:
        if n.type == "call_expression" and callee_name(src, n) in ("Menu", "Picker"):
            if any(m.startswith("agentMenu") for m in chain_modifiers(src, n)):
                return True
        n = n.parent
    return False

def deliberate(src, kind, target, types, path):
    f = os.path.basename(path)
    if f in SKIP_FILES: return SKIP_FILES[f]
    for t in types:
        if t in SKIP_TYPES: return SKIP_TYPES[t]
    code = text(src, target)
    if kind == "SecureField": return "secret (password, key, token): only the user"
    if kind == "Button" and (code.startswith('Button("")') or code.startswith("Button(\"\", ")) and "keyboardShortcut" in text(src, target.parent or target):
        return "invisible keyboard shortcut: Claude uses press_key / press_shortcut"
    if kind == "Button" and code.startswith('Button("")'):
        return "invisible keyboard shortcut: Claude uses press_key / press_shortcut"
    if kind == ".onTapGesture" and (code.startswith("Color.black.opacity") or code.startswith("Color.black.opacity(0.001)")):
        return "tap outside a window to close it: Claude uses <window>.close"
    if inside_system_container(src, target): return "system alert / context menu"
    return None

def label_hint(src, call):
    t = text(src, call)
    first = t.split("\n")[0]
    return first[:70]

skipped = []

def scan(path):
    src = open(path, "rb").read()
    lines = src.decode("utf8", "replace").split("\n")
    tree = parser.parse(src)
    found = []
    def visit(n):
        kind = None
        target = None
        if n.type == "call_expression":
            name = callee_name(src, n)
            if name in CONTROLS:
                kind, target = name, n
        if n.type == "navigation_expression":
            s = suffix_name(src, n)
            if s in TAP_MODIFIERS and n.parent is not None and n.parent.type == "call_expression":
                kind, target = "." + s, n.parent
        if kind:
            row = n.start_point[0]
            here = lines[row] if row < len(lines) else ""
            above = lines[row - 1] if row > 0 else ""
            types = enclosing_types(src, n)
            mods = chain_modifiers(src, target)
            covered = any(m.startswith(AGENT) for m in mods) or (kind == "Button" and inside_agent_menu(src, target))
            skip = "agent: skip" in here or "agent: skip" in above
            mine = any(t in SELF_REGISTERING for t in types)
            why = None if (covered or skip or mine) else deliberate(src, kind, target, types, path)
            inner = types[0].replace("func ", "") if types else None
            if why:
                skipped.append({"file": os.path.basename(path), "line": row + 1, "why": why})
            elif not (covered or skip or mine):
                found.append({"inner": inner, "file": os.path.basename(path), "line": row + 1, "kind": kind,
                              "code": label_hint(src, target).strip(), "in": " › ".join(reversed(types))})
        if n.type == "call_expression":
            name = callee_name(src, n)
            if name and name[0:1].isalpha():
                mods = chain_modifiers(src, n)
                calls.setdefault(name, []).append((os.path.basename(path), n.start_point[0] + 1,
                                                   any(m.startswith(AGENT) for m in mods)))
        for c in n.children:
            visit(c)
    visit(tree.root_node)
    return found

calls = {}      # name of a struct / func → [(file, line, covered at that call)]

def resolve_call_sites(found):
    # a small reusable component (struct or func) whose inner Button has no id is fine when every place
    # that uses it adds the id (funcs: only the uses in the same file, names like "row" repeat)
    out = []
    for x in found:
        name = x["inner"] or ""
        sites = calls.get(name, [])
        if x["in"].split(" › ")[-1].startswith("func "):
            sites = [s for s in sites if s[0] == x["file"]]
        if name and sites and all(s[2] for s in sites):
            skipped.append({"file": x["file"], "line": x["line"], "why": "id added where " + name + " is used"})
            continue
        out.append(x)
    return out

def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    root = args[0] if args else "."
    allf = []
    for f in sorted(glob.glob(os.path.join(root, "**/*.swift"), recursive=True)):
        allf += scan(f)
    allf = resolve_call_sites(allf)
    for x in allf: x.pop("inner", None)
    if "--json" in sys.argv:
        print(json.dumps(allf, ensure_ascii=False, indent=1))
    else:
        for x in allf:
            print(f'{x["file"]}:{x["line"]}  {x["kind"]:<14} {x["code"]}   [{x["in"]}]')
        if "--all" in sys.argv:
            for x in skipped: print(f'  skip {x["file"]}:{x["line"]}  {x["why"]}')
        print(f"\n{len(allf)} controls without an agent id" if allf else "Every control has an agent id ✓")
        print(f"{len(skipped)} deliberate exceptions (see --all)")
    sys.exit(1 if allf else 0)

if __name__ == "__main__":
    main()
