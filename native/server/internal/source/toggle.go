package source

import (
	"fmt"
	"regexp"
	"strings"
)

// taskMarker matches a GFM task-list item's checkbox marker at the start of a
// line: optional indent, any number of block quote ">", a bullet (-, * or +) or
// a number of up to nine digits with "." or ")", at least one blank, then "[ ]" /
// "[x]" / "[X]" and a blank or the end of the line (as comrak, else it is a link
// or text). The three capture groups are (everything up to and including the
// opening bracket), (the state char), (everything from the closing bracket on),
// so flipping is a single-character rewrite that preserves indentation, markers
// and the item text exactly. It is matched against a line without its trailing
// "\r". Blanks are spaces and tabs only, as in CommonMark.
//
// Neovim accepts exactly the same lines (`split_task_line` in
// lua/mdview/adapter/inbound_poll.lua); each test holds a copy of one case list.
var taskMarker = regexp.MustCompile(`^((?:[ \t]*>)*[ \t]*(?:[-*+]|[0-9]{1,9}[.)])[ \t]+\[)([ xX])(\](?:[ \t\v\f].*)?)$`)

// utf8BOM is the byte order mark some editors put in front of a file.
const utf8BOM = "\ufeff"

// sameTaskLine reports whether two lines are the same line apart from the state
// of their task marker. The browser's `expected` was rendered before an earlier
// tick of the same box (a double click sends tick, then untick, both against the
// original text), so "[ ]", "[x]" and "[X]" must compare equal.
func sameTaskLine(a, b string) bool {
	return neutralMarker(a) == neutralMarker(b)
}

func neutralMarker(s string) string {
	if m := taskMarker.FindStringSubmatch(s); m != nil {
		return m[1] + " " + m[3]
	}
	return s
}

// ToggleCheckbox flips the task-list checkbox on 1-based line `line` of the file
// at `path` to `checked`, writing the file back in place. A line without a task
// marker is ErrNoTarget and a line past the end ErrStale: a re-render can briefly
// race a rapid edit, and refusing to write garbage is safer than trusting a
// stale line number. A box that is in that state already is no error.
//
// Only the one marker character changes; the rest of the line, the line ending,
// and every other line are preserved exactly (also in a file whose lines end
// differently), so a checkbox toggle never reformats the user's document.
func ToggleCheckbox(path string, line int, checked bool) error {
	return ToggleCheckboxIf(path, line, checked, "")
}

// ToggleCheckboxIf is ToggleCheckbox that, when `expected` is not empty, also
// requires line `line` to hold exactly that text (without its line ending):
// the browser computed the line number from the render it was looking at, and
// an edit applied in between (a text field that gained lines, a block edit) may
// have moved it. A different line is ErrStale instead of toggling a neighbour.
func ToggleCheckboxIf(path string, line int, checked bool, expected string) error {
	if line < 1 {
		return fmt.Errorf("invalid line %d", line)
	}

	writeMu.Lock()
	defer writeMu.Unlock()

	target, content, perm, err := loadWatched(path)
	if err != nil {
		return err
	}

	lines := strings.Split(string(content), "\n") // a CRLF line keeps its "\r"
	if line > len(lines) {
		// Stale line number: the file shrank since the render.
		return ErrStale
	}

	text := strings.TrimSuffix(lines[line-1], "\r")
	eol := lines[line-1][len(text):]
	// Neovim reads a byte order mark away, so the relay has to look past it too.
	mark := ""
	if line == 1 && strings.HasPrefix(text, utf8BOM) {
		mark, text = utf8BOM, text[len(utf8BOM):]
		expected = strings.TrimPrefix(expected, utf8BOM)
	}
	if expected != "" && !sameTaskLine(text, strings.TrimSuffix(expected, "\r")) {
		return ErrStale
	}

	m := taskMarker.FindStringSubmatch(text)
	if m == nil {
		// Not a checkbox line — decline rather than corrupt it.
		return ErrNoTarget
	}

	want := " "
	if checked {
		want = "x"
	}
	if m[2] == want {
		return nil // already in the requested state; no write
	}
	lines[line-1] = mark + m[1] + want + m[3] + eol

	return writeThrough(target, []byte(strings.Join(lines, "\n")), content, perm)
}
