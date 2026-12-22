import Combine
import Foundation
import SwiftUI

struct TerminalCell: Equatable {
    var character: Character = " "
    var foreground: Color = .green
    var background: Color = .black
}

@MainActor
final class ANSITerminal: ObservableObject {
    @Published var rows: Int
    @Published var cols: Int
    @Published var fontSize: CGFloat = 13
    @Published private(set) var grid: [[TerminalCell]]

    private var cursorRow = 0
    private var cursorCol = 0
    private var currentFG: Color = .green
    private var currentBG: Color = .black
    private var pending = ""

    init(rows: Int = 24, cols: Int = 80) {
        self.rows = max(rows, 8)
        self.cols = max(cols, 20)
        self.grid = Array(repeating: Array(repeating: TerminalCell(), count: max(cols, 20)), count: max(rows, 8))
    }

    func resize(rows: Int, cols: Int) {
        let newRows = max(rows, 8)
        let newCols = max(cols, 20)
        var next = Array(repeating: Array(repeating: TerminalCell(foreground: currentFG, background: currentBG), count: newCols), count: newRows)
        for r in 0..<min(self.rows, newRows) {
            for c in 0..<min(self.cols, newCols) {
                next[r][c] = grid[r][c]
            }
        }
        self.rows = newRows
        self.cols = newCols
        self.grid = next
        cursorRow = min(cursorRow, newRows - 1)
        cursorCol = min(cursorCol, newCols - 1)
    }

    func feed(_ text: String) {
        pending += text
        parse()
        objectWillChange.send()
    }

    func reset() {
        pending = ""
        cursorRow = 0
        cursorCol = 0
        currentFG = .green
        currentBG = .black
        clear()
        objectWillChange.send()
    }

    private func parse() {
        var index = pending.startIndex
        while index < pending.endIndex {
            let ch = pending[index]
            if ch == "\u{1B}" {
                let rest = pending[index...]
                if rest.count == 1 { break }
                if let consumed = consumeEscape(from: index) {
                    index = consumed
                    continue
                } else {
                    break
                }
            }
            apply(ch)
            index = pending.index(after: index)
        }
        pending = String(pending[index...])
    }

    private func consumeEscape(from start: String.Index) -> String.Index? {
        let next = pending.index(after: start)
        guard next < pending.endIndex else { return nil }
        if pending[next] != "[" {
            return pending.index(after: next)
        }
        var cursor = pending.index(after: next)
        var params = ""
        while cursor < pending.endIndex {
            let ch = pending[cursor]
            if ch.isLetter || ch == "@" {
                applyCSI(params: params, command: ch)
                return pending.index(after: cursor)
            }
            params.append(ch)
            cursor = pending.index(after: cursor)
        }
        return nil
    }

    private func applyCSI(params: String, command: Character) {
        let values = params.split(separator: ";").compactMap { Int($0) }
        switch command {
        case "A": cursorRow = max(0, cursorRow - (values.first ?? 1))
        case "B": cursorRow = min(rows - 1, cursorRow + (values.first ?? 1))
        case "C": cursorCol = min(cols - 1, cursorCol + (values.first ?? 1))
        case "D": cursorCol = max(0, cursorCol - (values.first ?? 1))
        case "H", "f":
            cursorRow = max(0, min(rows - 1, (values.first ?? 1) - 1))
            cursorCol = max(0, min(cols - 1, (values.dropFirst().first ?? 1) - 1))
        case "J":
            if (values.first ?? 0) == 2 { clear() }
        case "K":
            for c in cursorCol..<cols { grid[cursorRow][c] = blank() }
        case "m":
            applySGR(values.isEmpty ? [0] : values)
        default:
            break
        }
    }

    private func applySGR(_ values: [Int]) {
        for value in values {
            switch value {
            case 0:
                currentFG = .green
                currentBG = .black
            case 30, 90: currentFG = .gray
            case 31, 91: currentFG = .red
            case 32, 92: currentFG = .green
            case 33, 93: currentFG = .yellow
            case 34, 94: currentFG = .blue
            case 35, 95: currentFG = .purple
            case 36, 96: currentFG = .cyan
            case 37, 97: currentFG = .white
            case 40: currentBG = .black
            case 41: currentBG = .red.opacity(0.4)
            case 42: currentBG = .green.opacity(0.3)
            case 44: currentBG = .blue.opacity(0.3)
            default: break
            }
        }
    }

    private func apply(_ ch: Character) {
        switch ch {
        case "\r":
            cursorCol = 0
        case "\n":
            cursorRow += 1
            if cursorRow >= rows { scroll() }
        case "\u{08}":
            cursorCol = max(0, cursorCol - 1)
        case "\t":
            cursorCol = min(cols - 1, ((cursorCol / 8) + 1) * 8)
        default:
            if cursorCol >= cols {
                cursorCol = 0
                cursorRow += 1
                if cursorRow >= rows { scroll() }
            }
            grid[cursorRow][cursorCol] = TerminalCell(character: ch, foreground: currentFG, background: currentBG)
            cursorCol += 1
        }
    }

    private func scroll() {
        grid.removeFirst()
        grid.append(Array(repeating: blank(), count: cols))
        cursorRow = rows - 1
    }

    private func clear() {
        grid = Array(repeating: Array(repeating: blank(), count: cols), count: rows)
        cursorRow = 0
        cursorCol = 0
    }

    private func blank() -> TerminalCell {
        TerminalCell(character: " ", foreground: currentFG, background: currentBG)
    }
}
