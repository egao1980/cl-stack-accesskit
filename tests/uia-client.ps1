#!/usr/bin/env pwsh
# The UI Automation client of the tests: a second process that reads one window
# of the test process through Windows' own UI Automation.
#
#   pwsh -NoProfile -File tests/uia-client.ps1
#
# It reads commands from standard input, one a line, fields between tabs, and
# answers each with one line, a Lisp form: (:ok VALUE) or (:error "TYPE").
# "attach HWND PID" comes first. It refuses a window that is not the process
# PID's, and every later command starts from that window's element: never from
# the desktop's root, never from the element with the focus, and no handler is
# registered outside the window. Other windows of the desktop hold private text.
#
# It can take the focus of its desktop, so it runs on a private one only and refuses
# to start on any other (cl-stack-accesskit/desktop makes them). UI Automation brings
# the window of an element to the front before Invoke, SetValue and the like, a hidden
# one too. This COM client turns that off with AutoSetFocus, which .NET's client cannot,
# and refuses every command when it is not off. That is not enough: the focus was once
# taken with it off, and the cause is not known.
# "set-focus" always asks for the focus, and is refused unless
# CL_STACK_ACCESSKIT_FOCUS_TEST is 1.
$ErrorActionPreference = "Stop"
$utf8 = [Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $utf8
[Console]::OutputEncoding = $utf8
Add-Type -TypeDefinition @'
using System;
using System.Collections;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Threading;

// Only the methods up to the last one used are declared; X.. hold a place in the table.
[ComImport, Guid("34723AFF-0C9D-49D0-9896-7AB52DF8CD8A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IAutomation2 {
  void X00(); void X01(); void X02();
  IElement ElementFromHandle(IntPtr hwnd);
  void X04(); void X05(); void X06(); void X07(); void X08(); void X09(); void X10(); void X11(); void X12();
  IWalker RawViewWalker();
  void X14(); void X15(); void X16(); void X17(); void X18(); void X19(); void X20(); void X21(); void X22(); void X23();
  void X24(); void X25(); void X26(); void X27(); void X28(); void X29(); void X30(); void X31();
  void AddPropertyChangedEventHandler(IElement element, int scope, IntPtr cacheRequest, IPropertyChangedHandler handler,
    [MarshalAs(UnmanagedType.SafeArray, SafeArraySubType = VarEnum.VT_I4)] int[] properties);
  void RemovePropertyChangedEventHandler(IElement element, IPropertyChangedHandler handler);
  void X34(); void X35(); void X36(); void X37(); void X38(); void X39(); void X40(); void X41(); void X42(); void X43();
  void X44(); void X45(); void X46(); void X47(); void X48(); void X49(); void X50(); void X51(); void X52(); void X53(); void X54();
  int GetAutoSetFocus();
  void PutAutoSetFocus(int on);
}
[ComImport, Guid("40CD37D4-C756-4B0C-8C6F-BDDFEEB13B50"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IPropertyChangedHandler {
  void HandlePropertyChangedEvent(IElement sender, int property, [MarshalAs(UnmanagedType.Struct)] object value);
}
[ComImport, Guid("D22108AA-8AC5-49A5-837B-37BBB3D7591E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IElement {
  void SetFocus(); void X1(); void X2(); void X3(); void X4(); void X5(); void X6();
  [return: MarshalAs(UnmanagedType.Struct)] object GetCurrentPropertyValue(int property);
  void X8(); void X9(); void X10(); void X11(); void X12();
  [return: MarshalAs(UnmanagedType.IUnknown)] object GetCurrentPattern(int pattern);
}
[ComImport, Guid("4042C624-389C-4AFC-A630-9DF854A541FC"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IWalker { void X0(); IElement FirstChild(IElement e); void X2(); IElement NextSibling(IElement e); }
[ComImport, Guid("FB377FBE-8EA6-46D5-9C73-6499642D3059"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IInvoke { void Invoke(); }
[ComImport, Guid("59213F4F-7346-49E5-B120-80555987A148"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IRangeValue { void SetValue(double value); }
[ComImport, Guid("A94CD8B1-0844-4CD6-9D2D-640537AB39E9"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IValue { void SetValue([MarshalAs(UnmanagedType.BStr)] string value); }
[ComImport, Guid("94CF8058-9B8D-4AB9-8BFD-4CD0A33C8C70"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IToggle { void Toggle(); }
[ComImport, Guid("32EBA289-3583-42C9-9C59-3B6D9A1E9B6A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IText { void X0(); void X1(); IRanges GetSelection(); void X3(); IRange DocumentRange(); }
[ComImport, Guid("CE4AE76A-E717-4C98-81EA-47371D028EB6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IRanges { int Length(); IRange Get(int index); }
[ComImport, Guid("A543CC6A-F4AE-494B-8239-C814481187A8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
interface IRange {
  IRange Clone(); void X1(); void X2();
  void ExpandToEnclosingUnit(int unit);
  void X4(); void X5(); void X6(); void X7(); void X8();
  [return: MarshalAs(UnmanagedType.BStr)] string GetText(int max);
  int Move(int unit, int count);
  int MoveEndpointByUnit(int endpoint, int unit, int count);
  void MoveEndpointByRange(int endpoint, IRange other, int otherEndpoint);
  void Select();
}

public static class Client {
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
  [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] static extern IntPtr GetThreadDesktop(uint thread);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)]
  static extern bool GetUserObjectInformationW(IntPtr handle, int index, System.Text.StringBuilder text, int size, out int needed);

  // The desktops cl-stack-accesskit/desktop makes are called so.
  static void RequirePrivateDesktop() {
    var name = new System.Text.StringBuilder(256);
    if (GetUserObjectInformationW(GetThreadDesktop(GetCurrentThreadId()), 2, name, 512, out _)
        && name.ToString().StartsWith("cl-stack-accesskit-", StringComparison.Ordinal)) return;
    Console.Error.WriteLine("refused: this client runs on a private desktop only, and this one is \"" + name + "\"");
    Environment.Exit(3);
  }
  const int ControlType = 30003, Name = 30005, IsEnabled = 30010, AutomationId = 30011, Value = 30045, ToggleState = 30086;
  static readonly string[] Kinds = ("Button Calendar CheckBox ComboBox Edit Hyperlink Image ListItem List Menu MenuBar MenuItem ProgressBar " +
    "RadioButton ScrollBar Slider Spinner StatusBar Tab TabItem Text ToolBar ToolTip Tree TreeItem Custom Group Thumb DataGrid DataItem " +
    "Document SplitButton Window Pane Header HeaderItem Table TitleBar Separator SemanticZoom AppBar").Split(' ');
  // of an element, and of a pattern as "Pattern.Property"
  static readonly Dictionary<string, int> Properties = new Dictionary<string, int> {
    {"BoundingRectangle", 30001}, {"ProcessId", 30002}, {"LocalizedControlType", 30004}, {"Name", Name}, {"HasKeyboardFocus", 30008},
    {"IsKeyboardFocusable", 30009}, {"IsEnabled", IsEnabled}, {"AutomationId", AutomationId}, {"ClassName", 30012}, {"HelpText", 30013},
    {"IsControlElement", 30016}, {"IsContentElement", 30017}, {"IsPassword", 30019}, {"IsOffscreen", 30022}, {"FrameworkId", 30024},
    {"IsRequiredForForm", 30025}, {"Value.Value", Value}, {"Value.IsReadOnly", 30046}, {"RangeValue.Value", 30047},
    {"RangeValue.IsReadOnly", 30048}, {"RangeValue.Minimum", 30049}, {"RangeValue.Maximum", 30050}, {"RangeValue.LargeChange", 30051},
    {"RangeValue.SmallChange", 30052}, {"Toggle.ToggleState", ToggleState} };
  static readonly SortedDictionary<string, int> Patterns = new SortedDictionary<string, int>(StringComparer.Ordinal) {
    {"Invoke", 10000}, {"Selection", 10001}, {"Value", 10002}, {"RangeValue", 10003}, {"Scroll", 10004}, {"ExpandCollapse", 10005},
    {"Grid", 10006}, {"GridItem", 10007}, {"MultipleView", 10008}, {"Window", 10009}, {"SelectionItem", 10010}, {"Dock", 10011},
    {"Table", 10012}, {"TableItem", 10013}, {"Text", 10014}, {"Toggle", 10015}, {"Transform", 10016}, {"ScrollItem", 10017},
    {"ItemContainer", 10019}, {"VirtualizedItem", 10020}, {"SynchronizedInput", 10021} };
  static readonly Dictionary<int, string> Watched = new Dictionary<int, string> {
    {Name, "AutomationElementIdentifiers.NameProperty"}, {Value, "ValuePatternIdentifiers.ValueProperty"},
    {IsEnabled, "AutomationElementIdentifiers.IsEnabledProperty"}, {ToggleState, "TogglePatternIdentifiers.ToggleStateProperty"} };
  const int Start = 0, End = 1, Character = 0, Word = 2, Subtree = 7;
  const int NotEnabled = unchecked((int)0x80040200), NotAvailable = unchecked((int)0x80040201);

  // Its message is the answer.
  class Refusal : Exception { public Refusal(string text) : base(text) { } }

  static IAutomation2 automation;
  static IWalker walker;
  static IElement root;
  static readonly Dictionary<string, IElement> vars = new Dictionary<string, IElement>();

  // The handler runs on threads of UI Automation.
  [ComVisible(true)]
  class Recorder : IPropertyChangedHandler {
    public readonly ConcurrentQueue<object[]> Seen = new ConcurrentQueue<object[]>();
    public void HandlePropertyChangedEvent(IElement sender, int property, object value) {
      string id = "";
      try { id = Text(sender, AutomationId); } catch (COMException e) when (e.HResult == NotAvailable) { }
      Seen.Enqueue(new object[] { Watched[property], id, Convert.ToString(Readable(property, value)) });
    }
  }
  static readonly Recorder recorder = new Recorder();

  static string Form(object value) {
    if (value == null) return "nil";
    if (value is bool b) return b ? "t" : "nil";
    if (value is string s) return "\"" + s.Replace("\\", "\\\\").Replace("\"", "\\\"") + "\"";
    if (value is double d) return d.ToString("0.0###############", CultureInfo.InvariantCulture) + "d0";
    if (value is IEnumerable list) { var parts = new List<string>(); foreach (var one in list) parts.Add(Form(one)); return "(" + string.Join(" ", parts) + ")"; }
    if (value is IFormattable f) return f.ToString(null, CultureInfo.InvariantCulture);
    return Form(value.ToString());
  }
  static object Readable(int property, object value) =>
    property == ToggleState && value is int state ? new[] { "Off", "On", "Indeterminate" }[state] : value;

  static object Get(IElement e, int property) => Readable(property, e.GetCurrentPropertyValue(property));
  static string Text(IElement e, int property) => e.GetCurrentPropertyValue(property) as string ?? "";
  static string Kind(IElement e) { int kind = (int)e.GetCurrentPropertyValue(ControlType) - 50000; return kind >= 0 && kind < Kinds.Length ? Kinds[kind] : "" + kind; }
  static IEnumerable<IElement> Children(IElement e) { for (var c = walker.FirstChild(e); c != null; c = walker.NextSibling(c)) yield return c; }

  // (KIND NAME AUTOMATION-ID CHILD...) of an element in the raw view.
  static object Dump(IElement e) {
    var parts = new List<object> { Kind(e), Text(e, Name), Text(e, AutomationId) };
    foreach (var child in Children(e)) parts.Add(Dump(child));
    return parts;
  }
  static IElement Find(IElement e, string id) {
    if (Text(e, AutomationId) == id) return e;
    foreach (var child in Children(e)) { var found = Find(child, id); if (found != null) return found; }
    return null;
  }

  static IElement Element(string name) => name == "root" ? root : vars.TryGetValue(name, out var e) ? e : throw new Refusal("no element " + name);
  static int Property(string name) => Properties.TryGetValue(name, out int id) ? id : throw new Refusal("no property " + name);
  static T Pattern<T>(string element, string pattern) where T : class =>
    Element(element).GetCurrentPattern(Patterns[pattern]) as T ?? throw new InvalidOperationException();
  static IRange Document(string element) => Pattern<IText>(element, "Text").DocumentRange();

  static void Call(string element, string method, string argument) {
    switch (method) {
      case "Invoke.Invoke": Pattern<IInvoke>(element, "Invoke").Invoke(); break;
      case "Toggle.Toggle": Pattern<IToggle>(element, "Toggle").Toggle(); break;
      case "Value.SetValue": Pattern<IValue>(element, "Value").SetValue(argument); break;
      // a number comes after "#"
      case "RangeValue.SetValue": Pattern<IRangeValue>(element, "RangeValue").SetValue(double.Parse(argument.Substring(1), CultureInfo.InvariantCulture)); break;
      default: throw new Refusal("no method " + method);
    }
  }

  static void CheckAutoSetFocus() {
    if (automation.GetAutoSetFocus() != 0) throw new Refusal("AutoSetFocus is on: no command is done");
  }

  static object Run(string[] f) {
    switch (f[0]) {
      case "attach": {
        vars.Clear(); root = null;
        var hwnd = new IntPtr(long.Parse(f[1]));
        GetWindowThreadProcessId(hwnd, out uint owner);
        if (owner == 0 || owner != uint.Parse(f[2])) throw new Refusal("not a window of the process");
        root = automation.ElementFromHandle(hwnd);
        return true;
      }
      // find NAME AUTOMATION-ID: keep the element under NAME.
      case "find": { var found = Find(root, f[2]); if (found != null) vars[f[1]] = found; return found != null; }
      case "dump": return Dump(Element(f[1]));
      case "kind": return Kind(Element(f[1]));
      // get NAME PROPERTY: a property of the element, asked for now.
      case "get": return Get(Element(f[1]), Property(f[2]));
      case "patterns": { var names = new List<object>(); foreach (var p in Patterns) if (Element(f[1]).GetCurrentPattern(p.Value) != null) names.Add(p.Key); return names; }
      // pattern NAME PATTERN PROPERTY: a property of a pattern, asked for now.
      case "pattern": return Get(Element(f[1]), Property(f[2] + "." + f[3]));
      // call NAME PATTERN METHOD [ARGUMENT]
      case "call": Call(f[1], f[2] + "." + f[3], f.Length > 4 ? f[4] : null); return true;
      case "set-focus":
        if (Environment.GetEnvironmentVariable("CL_STACK_ACCESSKIT_FOCUS_TEST") != "1") throw new Refusal("refused: SetFocus takes the focus of the desktop");
        Element(f[1]).SetFocus(); return true;
      case "text": return Document(f[1]).GetText(-1);
      case "selected-text": {
        var all = new List<object>(); var ranges = Pattern<IText>(f[1], "Text").GetSelection();
        for (int i = 0; i < ranges.Length(); i++) all.Add(ranges.Get(i).GetText(-1));
        return all;
      }
      // select-text NAME START END: characters from the start of the document.
      case "select-text": {
        var range = Document(f[1]);
        range.MoveEndpointByRange(End, range, Start);
        range.MoveEndpointByUnit(End, Character, int.Parse(f[3]));
        range.MoveEndpointByUnit(Start, Character, int.Parse(f[2]));
        range.Select();
        return range.GetText(-1);
      }
      // words NAME: the words the text unit Word steps over.
      case "words": {
        var range = Document(f[1]); var words = new List<object>();
        range.MoveEndpointByRange(End, range, Start);
        range.ExpandToEnclosingUnit(Word);
        do words.Add(range.GetText(-1)); while (words.Count < 50 && range.Move(Word, 1) == 1);
        return words;
      }
      case "watch": automation.AddPropertyChangedEventHandler(root, Subtree, IntPtr.Zero, recorder, new List<int>(Watched.Keys).ToArray()); return true;
      case "unwatch": automation.RemovePropertyChangedEventHandler(root, recorder); return true;
      // events: what the handler saw since the last call, ((PROPERTY AUTOMATION-ID VALUE)...).
      case "events": { var seen = new List<object>(); while (recorder.Seen.TryDequeue(out var item)) seen.Add(item); return seen; }
      // storm NAME COUNT: read the element COUNT times; how many reads answered.
      case "storm": {
        var e = Element(f[1]); int good = 0;
        for (int i = 0; i < int.Parse(f[2]); i++) try { e.GetCurrentPropertyValue(Name); good++; } catch (COMException x) when (x.HResult == NotAvailable) { }
        return good;
      }
      default: throw new Refusal("unknown command " + f[0]);
    }
  }

  // The names .NET's client has for the errors of UI Automation.
  static string What(Exception e) =>
    e is Refusal ? e.Message : e.HResult == NotEnabled ? "ElementNotEnabledException"
    : e.HResult == NotAvailable ? "ElementNotAvailableException" : e.GetType().Name;

  static void Loop() {
    string broken = null;
    try {
      automation = (IAutomation2)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("E22AD333-B25F-460C-83D0-0581107395C9")));
      automation.PutAutoSetFocus(0);
      CheckAutoSetFocus();
      walker = automation.RawViewWalker();
    } catch (Exception e) { broken = "no IUIAutomation2 with AutoSetFocus off, so no command is done: " + What(e); }
    for (string line; (line = Console.In.ReadLine()) != null;) {
      string answer;
      try {
        if (broken != null) throw new Refusal(broken);
        CheckAutoSetFocus();
        var value = Run(line.Split('\t'));
        answer = "(:ok " + Form(value) + ")";
      }
      catch (Exception e) { answer = "(:error " + Form(What(e)) + ")"; }
      Console.Out.WriteLine(answer.Replace("\r", "").Replace("\n", "\\n"));
      Console.Out.Flush();
    }
  }

  // Handlers need a thread without a message loop in the multithreaded apartment.
  public static void Main() {
    RequirePrivateDesktop();
    var thread = new Thread(Loop);
    thread.SetApartmentState(ApartmentState.MTA);
    thread.Start();
    thread.Join();
  }
}
'@
[Client]::Main()
