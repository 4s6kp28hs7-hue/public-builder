// The small changes to .NET for Idle Pro: patch <folder with the dlls> <folder for the changed ones>
// In the browser .NET can't start threads or wait, and half of System.Console isn't there. Each method below first asks a
// hook (a delegate of the new class System.IdleHooks of CoreLib, set by idlecs.dll); the old code stays in "<name>$old".
using Mono.Cecil; using Mono.Cecil.Cil; using System; using System.Collections.Generic; using System.IO; using System.Linq;

string from = args[0], to = args[1];
var resolver = new DefaultAssemblyResolver(); resolver.AddSearchDirectory(from);
var core = AssemblyDefinition.ReadAssembly(from + "/System.Private.CoreLib.dll", new ReaderParameters { AssemblyResolver = resolver, InMemory = true });
var cm = core.MainModule;
TypeDefinition T(ModuleDefinition m, string n) => m.GetType(n) ?? throw new Exception("no type " + n);
TypeReference sys(string n) => T(cm, "System." + n);
var hooks = new TypeDefinition("System", "IdleHooks", TypeAttributes.Public | TypeAttributes.Abstract | TypeAttributes.Sealed | TypeAttributes.BeforeFieldInit, cm.TypeSystem.Object);
cm.Types.Add(hooks);

// Action<…> or Func<…> with the types of a method
GenericInstanceType Delegate(MethodDefinition m) {
    var ts = new List<TypeReference>();
    // CoreLib must not refer to other libraries (the compiler would not take it for the first one): their types are objects
    TypeReference Own(TypeReference t) => m.Module == cm ? t : t.Resolve() is { } d && d.Module == cm ? d : d_(t.FullName) ?? cm.TypeSystem.Object;
    TypeReference d_(string n) => cm.GetType(n);
    if (m.HasThis) ts.Add(Own(m.DeclaringType));
    ts.AddRange(m.Parameters.Select(p => Own(p.ParameterType)));
    bool action = m.ReturnType.FullName == "System.Void";
    if (!action) ts.Add(Own(m.ReturnType));
    if (ts.Count == 0) ts.Add(cm.TypeSystem.Object);           // Action<object>, called with null
    var g = new GenericInstanceType(sys((action ? "Action`" : "Func`") + ts.Count));
    ts.ForEach(g.GenericArguments.Add);
    return g;
}
void Hook(ModuleDefinition mod, string type, string name, string hook, Func<MethodDefinition, bool> which = null) {
    var t = T(mod, type);
    var m = t.Methods.Where(x => x.Name == name && (which == null || which(x))).Single();
    var d = Delegate(m);
    var f = hooks.Fields.FirstOrDefault(x => x.Name == hook);
    if (f == null) hooks.Fields.Add(f = new FieldDefinition(hook, FieldAttributes.Public | FieldAttributes.Static, d));
    // the old code, under another name
    var old = new MethodDefinition(m.Name + "$old", m.Attributes & ~(MethodAttributes.Virtual | MethodAttributes.SpecialName | MethodAttributes.NewSlot), m.ReturnType) { ImplAttributes = m.ImplAttributes };
    foreach (var p in m.Parameters) old.Parameters.Add(new ParameterDefinition(p.Name, p.Attributes, p.ParameterType));
    bool hasBody = m.HasBody;
    if (hasBody) {
        old.Body = new MethodBody(old) { InitLocals = m.Body.InitLocals, MaxStackSize = m.Body.MaxStackSize };
        foreach (var v in m.Body.Variables) old.Body.Variables.Add(v);
        foreach (var i in m.Body.Instructions) {
            if (i.Operand is ParameterDefinition pd) i.Operand = pd.Index < 0 ? old.Body.ThisParameter : old.Parameters[pd.Index];
            old.Body.Instructions.Add(i);
        }
        foreach (var h in m.Body.ExceptionHandlers) old.Body.ExceptionHandlers.Add(h);
        t.Methods.Add(old);
    }
    m.ImplAttributes &= ~(MethodImplAttributes.AggressiveInlining | MethodImplAttributes.InternalCall);
    m.CustomAttributes.Clear();
    m.Body = new MethodBody(m);
    var il = m.Body.GetILProcessor();
    var field = mod == cm ? (FieldReference)f : mod.ImportReference(f);
    var open = d.ElementType.Resolve().Methods.Single(x => x.Name == "Invoke");
    var gi = mod == cm ? d : (GenericInstanceType)mod.ImportReference(d);
    var invoke = new MethodReference("Invoke", mod == cm ? open.ReturnType : mod.ImportReference(open.ReturnType, gi), gi) { HasThis = true };
    foreach (var p in open.Parameters) invoke.Parameters.Add(new ParameterDefinition(mod == cm ? p.ParameterType : mod.ImportReference(p.ParameterType, gi)));
    var plain = il.Create(OpCodes.Nop);
    il.Emit(OpCodes.Ldsfld, field); il.Emit(OpCodes.Brfalse, plain);
    il.Emit(OpCodes.Ldsfld, field);
    int n = m.Parameters.Count + (m.HasThis ? 1 : 0);
    for (int k = 0; k < n; k++) il.Emit(OpCodes.Ldarg, k == 0 && m.HasThis ? m.Body.ThisParameter : m.Parameters[k - (m.HasThis ? 1 : 0)]);
    if (n == 0 && m.ReturnType.FullName == "System.Void") il.Emit(OpCodes.Ldnull);
    il.Emit(OpCodes.Callvirt, invoke);
    if (m.ReturnType.FullName != "System.Void" && d.GenericArguments[^1].FullName == "System.Object" && m.ReturnType.FullName != "System.Object") il.Emit(OpCodes.Unbox_Any, m.ReturnType);
    il.Emit(OpCodes.Ret);
    il.Append(plain);
    if (!hasBody) { il.Emit(OpCodes.Ret); return; }          // it was in the runtime
    for (int k = 0; k < n; k++) il.Emit(OpCodes.Ldarg, k == 0 && m.HasThis ? m.Body.ThisParameter : m.Parameters[k - (m.HasThis ? 1 : 0)]);
    il.Emit(OpCodes.Call, old); il.Emit(OpCodes.Ret);
}
const string TH = "System.Threading.";
Hook(cm, TH + "Monitor", "ObjWait", "MonitorWait");
Hook(cm, TH + "Monitor", "ObjPulse", "MonitorPulse");
Hook(cm, TH + "Monitor", "ObjPulseAll", "MonitorPulseAll");
Hook(cm, TH + "WaitHandle", "WaitOneCore", "WaitOne");
Hook(cm, TH + "WaitHandle", "SignalAndWaitCore", "SignalAndWait");
Hook(cm, TH + "Thread", "StartCore", "ThreadStart");
Hook(cm, TH + "Thread", "Join", "ThreadJoin", m => m.Parameters.Count == 1 && m.Parameters[0].ParameterType.FullName == "System.Int32");
Hook(cm, TH + "Thread", "get_IsAlive", "ThreadAlive");
Hook(cm, TH + "Thread", "get_ThreadState", "ThreadState");
Hook(cm, TH + "Thread", "SleepInternal", "Sleep");
Hook(cm, TH + "Thread", "Yield", "ThreadYield");
Hook(cm, "System.Environment", "Exit", "Exit");
// the place in the source of a frame of the stack (e.StackTrace, e.ToString()): idlecs reads the symbols of the program
Hook(cm, "System.Diagnostics.StackFrame", "GetFileName", "FrameFile");
Hook(cm, "System.Diagnostics.StackFrame", "GetFileLineNumber", "FrameLine");
// true while the program is closing: the catch and finally blocks of the program look at it (Exit, Stop in the debugger)
hooks.Fields.Add(new FieldDefinition("Exiting", FieldAttributes.Public | FieldAttributes.Static, cm.TypeSystem.Boolean));
{
    // threads can start (idlecs runs them)
    var m = T(cm, TH + "Thread").Methods.Single(x => x.Name == "ThrowIfNoThreadStart"); m.Body = new MethodBody(m); m.Body.GetILProcessor().Emit(OpCodes.Ret);
    var g = T(cm, TH + "Thread").Methods.FirstOrDefault(x => x.Name == "get_IsThreadStartSupported");
    if (g != null) { g.Body = new MethodBody(g); var il = g.Body.GetILProcessor(); il.Emit(OpCodes.Ldc_I4_1); il.Emit(OpCodes.Ret); }
}
// WaitAny / WaitAll: a span can't go through a delegate, so they become an array
{
    var m = T(cm, TH + "WaitHandle").Methods.Single(x => x.Name == "WaitMultipleIgnoringSyncContextCore");
    var arr = new ArrayType(cm.TypeSystem.IntPtr);
    var d = new GenericInstanceType(sys("Func`4")); d.GenericArguments.Add(arr); d.GenericArguments.Add(cm.TypeSystem.Boolean); d.GenericArguments.Add(cm.TypeSystem.Int32); d.GenericArguments.Add(cm.TypeSystem.Int32);
    var f = new FieldDefinition("WaitMany", FieldAttributes.Public | FieldAttributes.Static, d); hooks.Fields.Add(f);
    var span = (GenericInstanceType)m.Parameters[0].ParameterType;
    var toArray = new MethodReference("ToArray", new ArrayType(span.ElementType.Resolve().GenericParameters[0]), span) { HasThis = true };
    var open = d.ElementType.Resolve().Methods.Single(x => x.Name == "Invoke");
    var invoke = new MethodReference("Invoke", open.ReturnType, d) { HasThis = true };
    foreach (var p in open.Parameters) invoke.Parameters.Add(new ParameterDefinition(p.ParameterType));
    var first = m.Body.Instructions[0]; var il = m.Body.GetILProcessor();
    // only when it would wait: with 0 milliseconds the old code answers
    foreach (var i in new[] { il.Create(OpCodes.Ldarg_2), il.Create(OpCodes.Brfalse, first), il.Create(OpCodes.Ldsfld, f), il.Create(OpCodes.Brfalse, first), il.Create(OpCodes.Ldsfld, f),
        il.Create(OpCodes.Ldarga, m.Parameters[0]), il.Create(OpCodes.Call, toArray), il.Create(OpCodes.Ldarg_1), il.Create(OpCodes.Ldarg_2), il.Create(OpCodes.Callvirt, invoke), il.Create(OpCodes.Ret) })
        il.InsertBefore(first, i);
}
Directory.CreateDirectory(to);

var con = AssemblyDefinition.ReadAssembly(from + "/System.Console.dll", new ReaderParameters { AssemblyResolver = resolver, InMemory = true }).MainModule;
const string CP = "System.ConsolePal";
Hook(con, CP, "ReadKey", "ConsoleKey");
Hook(con, CP, "OpenStandardInput", "ConsoleIn", m => m.Parameters.Count == 0);
Hook(con, CP, "OpenStandardOutput", "ConsoleOut");
Hook(con, CP, "OpenStandardError", "ConsoleError");
{
    var g = T(con, CP).Methods.Single(x => x.Name == "get_InputEncoding"); var o = T(con, CP).Methods.Single(x => x.Name == "get_OutputEncoding");
    g.Body = new MethodBody(g); var il = g.Body.GetILProcessor(); il.Emit(OpCodes.Call, o); il.Emit(OpCodes.Ret);
}
// what doesn't exist in the terminal of Idle Pro: nothing happens, and the sizes are the usual ones
void Answer(string name, object value, Func<MethodDefinition, bool> which = null) {
    foreach (var m in T(con, CP).Methods.Where(x => x.Name == name && (which == null || which(x))).ToList()) {
        m.Body = new MethodBody(m); var il = m.Body.GetILProcessor();
        if (value is int n) il.Emit(OpCodes.Ldc_I4, n); else if (value is string s) il.Emit(OpCodes.Ldstr, s);
        il.Emit(OpCodes.Ret);
    }
}
Hook(con, CP, "Clear", "ConsoleClear");
foreach (var n in new[] { "ResetColor", "Beep", "SetCursorPosition", "SetWindowPosition", "SetWindowSize", "SetBufferSize", "set_CursorVisible", "set_CursorSize", "set_CursorLeft", "set_CursorTop", "set_Title", "set_WindowWidth", "set_WindowHeight", "set_WindowLeft", "set_WindowTop", "set_BufferWidth", "set_BufferHeight", "set_TreatControlCAsInput", "SetConsoleInputEncoding", "SetConsoleOutputEncoding", "MoveBufferArea" }) Answer(n, null);
foreach (var (n, v) in new (string, object)[] { ("get_WindowWidth", 80), ("get_BufferWidth", 80), ("get_WindowHeight", 25), ("get_BufferHeight", 25), ("get_LargestWindowWidth", 80), ("get_LargestWindowHeight", 25), ("get_WindowLeft", 0), ("get_WindowTop", 0),
    ("get_CursorVisible", 1), ("get_CursorSize", 100), ("get_KeyAvailable", 0), ("get_TreatControlCAsInput", 0), ("get_CapsLock", 0), ("get_NumberLock", 0), ("get_Title", "Idle Pro"), ("get_CursorLeft", 0), ("get_CursorTop", 0) }) Answer(n, v);
{
    var m = T(con, CP).Methods.Single(x => x.Name == "GetCursorPosition");
    m.Body = new MethodBody(m) { InitLocals = true }; m.Body.Variables.Add(new VariableDefinition(m.ReturnType));
    var il = m.Body.GetILProcessor(); il.Emit(OpCodes.Ldloc_0); il.Emit(OpCodes.Ret);
}
// the colors are remembered, not shown
foreach (var (n, start) in new[] { ("ForegroundColor", 7), ("BackgroundColor", 0) }) {
    var t = T(con, CP); var get = t.Methods.Single(x => x.Name == "get_" + n); var set = t.Methods.Single(x => x.Name == "set_" + n);
    var f = new FieldDefinition("idle_" + n, FieldAttributes.Private | FieldAttributes.Static, con.TypeSystem.Int32); t.Fields.Add(f);
    get.Body = new MethodBody(get); var il = get.Body.GetILProcessor(); il.Emit(OpCodes.Ldsfld, f); il.Emit(OpCodes.Ldc_I4, start); il.Emit(OpCodes.Xor); il.Emit(OpCodes.Ret);
    set.Body = new MethodBody(set); il = set.Body.GetILProcessor(); il.Emit(OpCodes.Ldarg_0); il.Emit(OpCodes.Ldc_I4, start); il.Emit(OpCodes.Xor); il.Emit(OpCodes.Stsfld, f); il.Emit(OpCodes.Ret);
}
con.Write(to + "/System.Console.dll");
if (cm.AssemblyReferences.Count > 0) throw new Exception("CoreLib refers to " + cm.AssemblyReferences[0]);
core.Write(to + "/System.Private.CoreLib.dll");       // after the console: its hooks are here too
foreach (var f in hooks.Fields) Console.WriteLine(f.Name + ": " + f.FieldType.FullName);
