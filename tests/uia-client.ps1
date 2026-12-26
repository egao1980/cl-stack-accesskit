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
$ErrorActionPreference = "Stop"
$utf8 = [Text.UTF8Encoding]::new($false)
[Console]::InputEncoding = $utf8
[Console]::OutputEncoding = $utf8
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
Add-Type -ReferencedAssemblies UIAutomationClient, UIAutomationTypes, System.Collections.Concurrent, System.Runtime -TypeDefinition @'
using System;
using System.Collections.Concurrent;
using System.Runtime.InteropServices;
using System.Windows.Automation;
public static class Native {
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
}
// Handlers run on threads of UI Automation, where a script block cannot.
public static class Recorder {
  public static readonly ConcurrentQueue<string[]> Seen = new ConcurrentQueue<string[]>();
  static void OnProperty(object sender, AutomationPropertyChangedEventArgs e) {
    string id = "";
    try { id = ((AutomationElement)sender).Current.AutomationId; } catch (ElementNotAvailableException) { }
    Seen.Enqueue(new[] { e.Property.ProgrammaticName, id, Convert.ToString(e.NewValue) });
  }
  public static void Watch(AutomationElement element) {
    Automation.AddAutomationPropertyChangedEventHandler(element, TreeScope.Subtree, OnProperty,
      AutomationElement.NameProperty, ValuePattern.ValueProperty, AutomationElement.IsEnabledProperty,
      TogglePattern.ToggleStateProperty);
  }
  public static void Stop(AutomationElement element) {
    Automation.RemoveAutomationPropertyChangedEventHandler(element, OnProperty);
  }
}
'@

$root = $null
$vars = @{}

function ConvertTo-Form($value) {
  if ($null -eq $value) { return "nil" }
  if ($value -is [bool]) { return $(if ($value) { "t" } else { "nil" }) }
  if ($value -is [string]) { return '"' + $value.Replace('\', '\\').Replace('"', '\"') + '"' }
  if ($value -is [enum]) { return ConvertTo-Form "$value" }
  if ($value -is [double] -or $value -is [single]) { return ([double]$value).ToString("0.0###############", [cultureinfo]::InvariantCulture) + "d0" }
  if ($value -is [valuetype]) { return ([IFormattable]$value).ToString($null, [cultureinfo]::InvariantCulture) }
  if ($value -is [System.Collections.IEnumerable]) { return "(" + ((@($value) | ForEach-Object { ConvertTo-Form $_ }) -join " ") + ")" }
  return ConvertTo-Form "$value"
}

function Get-Kind($element) { $element.Current.ControlType.ProgrammaticName -replace '^ControlType\.', '' }

# (KIND NAME AUTOMATION-ID CHILD...) of an element in the raw view.
function Get-Dump($element) {
  $walker = [System.Windows.Automation.TreeWalker]::RawViewWalker
  $parts = [System.Collections.Generic.List[object]]::new()
  $parts.Add((Get-Kind $element)); $parts.Add($element.Current.Name); $parts.Add($element.Current.AutomationId)
  $child = $walker.GetFirstChild($element)
  while ($child) { $parts.Add((Get-Dump $child)); $child = $walker.GetNextSibling($child) }
  return , $parts.ToArray()
}

function Get-Element($name) { if ($name -eq "root") { $root } elseif ($vars.ContainsKey($name)) { $vars[$name] } else { throw "no element $name" } }

function Get-PatternType([string]$name) {
  [AppDomain]::CurrentDomain.GetAssemblies() | ForEach-Object { $_.GetType("System.Windows.Automation.${name}Pattern") } | Where-Object { $_ } | Select-Object -First 1
}

function Get-Pattern($element, [string]$name) { $element.GetCurrentPattern((Get-PatternType $name)::Pattern) }

# By a method: PowerShell drops the exception of a property such as
# $element.Current.Name and answers nothing for an element that is gone.
function Get-Property($element, [type]$type, [string]$name) { $element.GetCurrentPropertyValue($type::"${name}Property") }
function Invoke-Command1([string[]]$f) {
  switch ($f[0]) {
    "attach" {
      $script:vars = @{}
      $hwnd = [IntPtr]::new([long]$f[1]); $owner = [uint32]0
      [void][Native]::GetWindowThreadProcessId($hwnd, [ref]$owner)
      if ($owner -eq 0 -or $owner -ne [uint32]$f[2]) { throw "not a window of the process" }
      $script:root = [System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
      return $true
    }
    # find NAME AUTOMATION-ID: keep the element under NAME.
    "find" {
      $condition = [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty, $f[2])
      $found = $root.FindFirst([System.Windows.Automation.TreeScope]::Subtree, $condition)
      if ($found) { $vars[$f[1]] = $found }
      return [bool]$found
    }
    "dump" { return , (Get-Dump (Get-Element $f[1])) }
    "kind" { return Get-Kind (Get-Element $f[1]) }
    # get NAME PROPERTY: a property of the element, asked for now.
    "get" {
      $value = Get-Property (Get-Element $f[1]) ([System.Windows.Automation.AutomationElement]) $f[2]
      if ($value -is [System.Windows.Rect]) { return , @($value.X, $value.Y, $value.Width, $value.Height) }
      return $value
    }
    "patterns" { return , @((Get-Element $f[1]).GetSupportedPatterns() | ForEach-Object { ($_.ProgrammaticName -replace 'PatternIdentifiers\.Pattern$', '') } | Sort-Object) }
    # pattern NAME PATTERN PROPERTY: a property of a pattern, asked for now.
    "pattern" { return Get-Property (Get-Element $f[1]) (Get-PatternType $f[2]) $f[3] }
    # call NAME PATTERN METHOD [ARGUMENT]: a string, or a number after "#".
    "call" {
      $pattern = Get-Pattern (Get-Element $f[1]) $f[2]
      $arguments = @($f | Select-Object -Skip 4 | ForEach-Object { if ($_.StartsWith("#")) { [double]::Parse($_.Substring(1), [cultureinfo]::InvariantCulture) } else { $_ } })
      [void]$pattern.($f[3]).Invoke($arguments)
      return $true
    }
    "set-focus" { (Get-Element $f[1]).SetFocus(); return $true }
    "text" { return (Get-Pattern (Get-Element $f[1]) "Text").DocumentRange.GetText(-1) }
    "selected-text" { return , @((Get-Pattern (Get-Element $f[1]) "Text").GetSelection() | ForEach-Object { $_.GetText(-1) }) }
    # select-text NAME START END: characters from the start of the document.
    "select-text" {
      $range = (Get-Pattern (Get-Element $f[1]) "Text").DocumentRange
      $start = [System.Windows.Automation.Text.TextPatternRangeEndpoint]::Start; $end = [System.Windows.Automation.Text.TextPatternRangeEndpoint]::End
      $character = [System.Windows.Automation.Text.TextUnit]::Character
      $range.MoveEndpointByRange($end, $range, $start)
      [void]$range.MoveEndpointByUnit($end, $character, [int]$f[3])
      [void]$range.MoveEndpointByUnit($start, $character, [int]$f[2])
      $range.Select()
      return $range.GetText(-1)
    }
    # words NAME: the words the text unit Word steps over.
    "words" {
      $range = (Get-Pattern (Get-Element $f[1]) "Text").DocumentRange.Clone()
      $start = [System.Windows.Automation.Text.TextPatternRangeEndpoint]::Start; $end = [System.Windows.Automation.Text.TextPatternRangeEndpoint]::End
      $range.MoveEndpointByRange($end, $range, $start)
      $range.ExpandToEnclosingUnit([System.Windows.Automation.Text.TextUnit]::Word)
      $words = [System.Collections.Generic.List[object]]::new()
      do { $words.Add($range.GetText(-1)) } while ($words.Count -lt 50 -and $range.Move([System.Windows.Automation.Text.TextUnit]::Word, 1) -eq 1)
      return , $words.ToArray()
    }
    "watch" { [Recorder]::Watch($root); return $true }
    "unwatch" { [Recorder]::Stop($root); return $true }
    # events: what the handlers saw since the last call, ((PROPERTY AUTOMATION-ID VALUE)...).
    "events" {
      $seen = [System.Collections.Generic.List[object]]::new(); $item = $null
      while ([Recorder]::Seen.TryDequeue([ref]$item)) { $seen.Add($item) }
      return , $seen.ToArray()
    }
    # storm NAME COUNT: read the element COUNT times; how many reads answered.
    "storm" {
      $element = Get-Element $f[1]; $good = 0
      foreach ($i in 1..[int]$f[2]) { try { [void](Get-Property $element ([System.Windows.Automation.AutomationElement]) "Name"); $good++ } catch [System.Windows.Automation.ElementNotAvailableException] { } }
      return $good
    }
    default { throw "unknown command $($f[0])" }
  }
}

while ($null -ne ($line = [Console]::In.ReadLine())) {
  try { $answer = "(:ok " + (ConvertTo-Form (Invoke-Command1 $line.Split("`t"))) + ")" }
  catch {
    $e = $_.Exception
    while ($e.InnerException) { $e = $e.InnerException }
    $answer = "(:error " + (ConvertTo-Form $e.GetType().Name) + ")"
  }
  [Console]::Out.WriteLine($answer.Replace("`r", "").Replace("`n", '\n'))
  [Console]::Out.Flush()
}
