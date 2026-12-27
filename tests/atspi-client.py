#!/usr/bin/python3
"""A client of the accessibility bus (AT-SPI) for the tests on Linux.

One command a process, so that libatspi's cache never answers for the program.
The program that is asked is the parent process. Answers are Lisp data.

  on | off          say that an assistive technology is there, or that none is
  dump              (depth role name id (state...) value (x y width height)) per element
  act ID INDEX      do the action with the number INDEX of the element ID
  actions ID        the names of its actions
  focus ID          ask for the keyboard focus
  value ID NUMBER   set the value
"""
import os
import sys
import time

import gi

gi.require_version("Atspi", "2.0")
from gi.repository import Atspi, Gio, GLib  # noqa: E402


def lisp(value):
    if value is None:
        return "nil"
    if isinstance(value, str):
        return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'
    if isinstance(value, (list, tuple)):
        return "(" + " ".join(lisp(item) for item in value) + ")"
    if isinstance(value, float):
        return repr(value) + "d0"
    return str(value)


def tell_status(enabled):
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)
    bus.call_sync(
        "org.a11y.Bus", "/org/a11y/bus", "org.freedesktop.DBus.Properties", "Set",
        GLib.Variant("(ssv)", ("org.a11y.Status", "IsEnabled", GLib.Variant("b", enabled))),
        None, Gio.DBusCallFlags.NONE, 10000, None)


def children(element):
    for index in range(element.get_child_count()):
        child = element.get_child_at_index(index)
        if child is not None:
            yield child


def windows():
    """The windows of the parent process, as soon as it has some."""
    end = time.monotonic() + 15
    while time.monotonic() < end:
        for application in children(Atspi.get_desktop(0)):
            try:
                if application.get_process_id() == os.getppid():
                    found = list(children(application))
                    if found:
                        return found
            except GLib.Error:
                pass  # an application that has just gone
        time.sleep(0.05)
    sys.exit("the program has no window on the accessibility bus")


def walk(element, depth=0):
    yield element, depth
    for child in children(element):
        yield from walk(child, depth + 1)


def identity(element):
    return element.get_accessible_id() or ""


def find(name):
    for window in windows():
        for element, _ in walk(window):
            if identity(element) == name:
                return element
    sys.exit("no element " + name)


def describe(element, depth):
    states = [state.value_nick for state in element.get_state_set().get_states()]
    value = element.get_value_iface()
    component = element.get_component_iface()
    box = component.get_extents(Atspi.CoordType.SCREEN) if component else None
    return [depth, element.get_role_name(), element.get_name(), identity(element), states,
            float(value.get_current_value()) if value else None,
            [box.x, box.y, box.width, box.height] if box else None]


def main(command, *arguments):
    if command in ("on", "off"):
        tell_status(command == "on")
    elif command == "dump":
        for window in windows():
            for element, depth in walk(window):
                print(lisp(describe(element, depth)))
    elif command == "actions":
        actions = find(arguments[0]).get_action_iface()
        print(lisp([actions.get_action_name(i) for i in range(actions.get_n_actions())] if actions else None))
    elif command == "act":
        print("t" if find(arguments[0]).get_action_iface().do_action(int(arguments[1])) else "nil")
    elif command == "focus":
        print("t" if find(arguments[0]).get_component_iface().grab_focus() else "nil")
    elif command == "value":
        print("t" if find(arguments[0]).get_value_iface().set_current_value(float(arguments[1])) else "nil")
    else:
        sys.exit("unknown command " + command)


main(*sys.argv[1:])
