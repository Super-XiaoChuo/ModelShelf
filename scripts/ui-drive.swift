// Acceptance helper: posts real mouse events and lists windows of one app.
// Needs Accessibility permission for the invoking terminal. Not part of the app.
//   ui-drive windows APPNAME            -> "id x y w h title" per on-screen window
//   ui-drive click X Y
//   ui-drive drag X1 Y1 X2 Y2 [seconds] -> press, move in steps, release
import AppKit
import CoreGraphics

let a = CommandLine.arguments
func post(_ type: CGEventType, _ p: CGPoint) {
  let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)!
  e.post(tap: .cghidEventTap)
}
func num(_ i: Int) -> CGFloat { CGFloat(Double(a[i])!) }
switch a.count > 1 ? a[1] : "" {
case "windows":
  let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
  for w in list where (w[kCGWindowOwnerName as String] as? String) == a[2] {
    let b = w[kCGWindowBounds as String] as! [String: CGFloat]
    print(w[kCGWindowNumber as String] as! Int, Int(b["X"]!), Int(b["Y"]!), Int(b["Width"]!), Int(b["Height"]!),
      (w[kCGWindowName as String] as? String) ?? "")
  }
case "click":
  let p = CGPoint(x: num(2), y: num(3))
  post(.mouseMoved, p); usleep(150_000)
  post(.leftMouseDown, p); usleep(80_000); post(.leftMouseUp, p)
case "drag":
  let from = CGPoint(x: num(2), y: num(3)), to = CGPoint(x: num(4), y: num(5))
  let seconds = a.count > 6 ? Double(a[6])! : 1.5
  post(.mouseMoved, from); usleep(200_000)
  post(.leftMouseDown, from); usleep(250_000)
  let steps = 40
  for i in 1...steps {
    let t = CGFloat(i) / CGFloat(steps)
    post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
    usleep(useconds_t(seconds * 1_000_000 / Double(steps)))
  }
  usleep(400_000)
  post(.leftMouseUp, to)
default:
  FileHandle.standardError.write(Data("usage: ui-drive windows APP | click X Y | drag X1 Y1 X2 Y2 [seconds]\n".utf8))
  exit(2)
}
