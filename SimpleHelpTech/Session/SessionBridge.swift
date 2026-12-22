import Foundation

enum SessionBridge {
    static let bootstrap = """
    (function() {
      if (window.__shTechBridge) { return true; }
      const state = {
        cursorX: 0.5,
        cursorY: 0.5,
        dragging: false
      };

      function sessionUI() {
        return window.sessionUI || null;
      }

      function canvas() {
        return document.getElementById('remote-screen-canvas');
      }

      function canvasPoint() {
        const c = canvas();
        if (!c) { return null; }
        const rect = c.getBoundingClientRect();
        return {
          clientX: rect.left + (rect.width * state.cursorX),
          clientY: rect.top + (rect.height * state.cursorY),
          rect: rect
        };
      }

      function mouseEvent(button) {
        const pt = canvasPoint();
        if (!pt) { return null; }
        return { clientX: pt.clientX, clientY: pt.clientY, button: button || 0 };
      }

      function moveCursor(dx, dy) {
        state.cursorX = Math.min(0.995, Math.max(0.005, state.cursorX + dx));
        state.cursorY = Math.min(0.995, Math.max(0.005, state.cursorY + dy));
        const ui = sessionUI();
        const event = mouseEvent(0);
        if (ui && ui.mouseHandler && event) {
          ui.mouseHandler.handleMouseMoveEvent(event);
        }
        return true;
      }

      function click(button, count) {
        const ui = sessionUI();
        const event = mouseEvent(button);
        if (!ui || !ui.mouseHandler || !event) { return false; }
        const times = count || 1;
        for (let i = 0; i < times; i++) {
          ui.mouseHandler.handleMouseDownEvent(event);
          ui.mouseHandler.handleMouseUpEvent(event);
        }
        return true;
      }

      function buttonDown(button) {
        const ui = sessionUI();
        const event = mouseEvent(button);
        if (!ui || !ui.mouseHandler || !event) { return false; }
        state.dragging = true;
        ui.mouseHandler.handleMouseDownEvent(event);
        return true;
      }

      function buttonUp(button) {
        const ui = sessionUI();
        const event = mouseEvent(button);
        if (!ui || !ui.mouseHandler || !event) { return false; }
        state.dragging = false;
        ui.mouseHandler.handleMouseUpEvent(event);
        return true;
      }

      function scroll(amount) {
        const ui = sessionUI();
        if (ui && ui.mouseHandler && typeof ui.mouseHandler.sendWheelMessage === 'function') {
          ui.mouseHandler.sendWheelMessage(amount);
          return true;
        }
        const c = canvas();
        if (!c) { return false; }
        c.dispatchEvent(new WheelEvent('wheel', { deltaY: amount * 20, bubbles: true, cancelable: true }));
        return true;
      }

      function keyEvent(type, key, code, mods) {
        const event = new KeyboardEvent(type, {
          key: key,
          code: code || key,
          bubbles: true,
          cancelable: true,
          ctrlKey: !!(mods && mods.ctrl),
          altKey: !!(mods && mods.alt),
          metaKey: !!(mods && mods.meta),
          shiftKey: !!(mods && mods.shift)
        });
        window.dispatchEvent(event);
        return true;
      }

      function tapKey(key, code, mods) {
        keyEvent('keydown', key, code, mods);
        keyEvent('keyup', key, code, mods);
        return true;
      }

      function pasteText(text) {
        const ui = sessionUI();
        if (ui && ui.keyHandler && typeof ui.keyHandler.sendTextAsTypedKeys === 'function') {
          ui.keyHandler.sendTextAsTypedKeys(text);
          return true;
        }
        return false;
      }

      function clickControl(id) {
        const el = document.getElementById(id);
        if (!el) { return false; }
        el.click();
        return true;
      }

      function fit() {
        const ui = sessionUI();
        if (ui && typeof ui.setZoomToFit === 'function') {
          ui.setZoomToFit();
          return true;
        }
        return clickControl('sh-control-fit');
      }

      function cad() {
        return clickControl('sh-control-cad');
      }

      function terminal() {
        const ui = sessionUI();
        if (ui && typeof ui.toggleTerminal === 'function') {
          ui.toggleTerminal();
          return true;
        }
        return clickControl('sh-control-terminal');
      }

      function isSessionPage() {
        return !!document.getElementById('remote-screen-canvas') || !!document.getElementById('sh-controlBar');
      }

      window.__shTechBridge = {
        moveCursor: moveCursor,
        click: click,
        buttonDown: buttonDown,
        buttonUp: buttonUp,
        scroll: scroll,
        tapKey: tapKey,
        keyEvent: keyEvent,
        pasteText: pasteText,
        fit: fit,
        cad: cad,
        terminal: terminal,
        isSessionPage: isSessionPage
      };
      return true;
    })();
    """

    static func moveCursor(dx: Double, dy: Double) -> String {
        "window.__shTechBridge && window.__shTechBridge.moveCursor(\(dx), \(dy));"
    }

    static func click(button: Int, count: Int) -> String {
        "window.__shTechBridge && window.__shTechBridge.click(\(button), \(count));"
    }

    static func scroll(_ amount: Int) -> String {
        "window.__shTechBridge && window.__shTechBridge.scroll(\(amount));"
    }

    static func tapKey(key: String, code: String, ctrl: Bool, alt: Bool, meta: Bool, shift: Bool) -> String {
        let escapedKey = jsEscape(key)
        let escapedCode = jsEscape(code)
        return "window.__shTechBridge && window.__shTechBridge.tapKey('\(escapedKey)', '\(escapedCode)', {ctrl:\(ctrl), alt:\(alt), meta:\(meta), shift:\(shift)});"
    }

    static func paste(_ text: String) -> String {
        "window.__shTechBridge && window.__shTechBridge.pasteText('\(jsEscape(text))');"
    }

    static let fit = "window.__shTechBridge && window.__shTechBridge.fit();"
    static let cad = "window.__shTechBridge && window.__shTechBridge.cad();"
    static let terminal = "window.__shTechBridge && window.__shTechBridge.terminal();"
    static let isSessionPage = "window.__shTechBridge && window.__shTechBridge.isSessionPage();"

    private static func jsEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
    }
}
