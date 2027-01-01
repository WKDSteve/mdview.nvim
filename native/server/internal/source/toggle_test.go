package source

import (
	"errors"
	"os"
	"path/filepath"
	"testing"
)

func writeTemp(t *testing.T, content string) string {
	t.Helper()
	dir := t.TempDir()
	path := filepath.Join(dir, "doc.md")
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	return path
}

func read(t *testing.T, path string) string {
	t.Helper()
	b, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestToggleCheckbox_ChecksAnUncheckedBox(t *testing.T) {
	path := writeTemp(t, "# T\n\n- [ ] alpha\n- [ ] beta\n")
	if err := ToggleCheckbox(path, 3, true); err != nil {
		t.Fatal(err)
	}
	if got, want := read(t, path), "# T\n\n- [x] alpha\n- [ ] beta\n"; got != want {
		t.Fatalf("got %q, want %q", got, want)
	}
}

func TestToggleCheckbox_UnchecksAndPreservesText(t *testing.T) {
	path := writeTemp(t, "- [x] done thing\n")
	if err := ToggleCheckbox(path, 1, false); err != nil {
		t.Fatal(err)
	}
	if got, want := read(t, path), "- [ ] done thing\n"; got != want {
		t.Fatalf("got %q, want %q", got, want)
	}
}

func TestToggleCheckbox_PreservesIndentAndBulletStyle(t *testing.T) {
	path := writeTemp(t, "- [ ] parent\n  * [ ] nested star\n")
	if err := ToggleCheckbox(path, 2, true); err != nil {
		t.Fatal(err)
	}
	if got, want := read(t, path), "- [ ] parent\n  * [x] nested star\n"; got != want {
		t.Fatalf("got %q, want %q", got, want)
	}
}

func TestToggleCheckbox_PreservesCRLF(t *testing.T) {
	path := writeTemp(t, "- [ ] a\r\n- [ ] b\r\n")
	if err := ToggleCheckbox(path, 2, true); err != nil {
		t.Fatal(err)
	}
	if got, want := read(t, path), "- [ ] a\r\n- [x] b\r\n"; got != want {
		t.Fatalf("got %q, want %q", got, want)
	}
}

func TestToggleCheckbox_NoOpWhenAlreadyInState(t *testing.T) {
	path := writeTemp(t, "- [x] already\n")
	before, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := ToggleCheckbox(path, 1, true); err != nil {
		t.Fatal(err)
	}
	if read(t, path) != "- [x] already\n" {
		t.Fatal("content changed on a no-op toggle")
	}
	_ = before
}

func TestToggleCheckbox_DeclinesNonCheckboxLine(t *testing.T) {
	path := writeTemp(t, "# heading\n\njust a paragraph\n")
	if err := ToggleCheckbox(path, 3, true); !errors.Is(err, ErrNoTarget) {
		t.Fatalf("err = %v, want ErrNoTarget", err)
	}
	if read(t, path) != "# heading\n\njust a paragraph\n" {
		t.Fatal("a non-checkbox line was modified")
	}
}

func TestToggleCheckbox_DeclinesStaleLineNumber(t *testing.T) {
	path := writeTemp(t, "- [ ] only line\n")
	if err := ToggleCheckbox(path, 99, true); !errors.Is(err, ErrStale) {
		t.Fatalf("err = %v, want ErrStale", err)
	}
	if read(t, path) != "- [ ] only line\n" {
		t.Fatal("content changed for an out-of-range line")
	}
}

func TestToggleCheckbox_RejectsInvalidLine(t *testing.T) {
	path := writeTemp(t, "- [ ] a\n")
	if err := ToggleCheckbox(path, 0, true); err == nil {
		t.Fatal("expected an error for line 0")
	}
}

func TestToggleCheckboxIf_DoubleClickTickThenUntick(t *testing.T) {
	// Both requests carry the text the browser rendered, "[ ]".
	path := writeTemp(t, "- [ ] one\n")
	if err := ToggleCheckboxIf(path, 1, true, "- [ ] one"); err != nil {
		t.Fatal(err)
	}
	if err := ToggleCheckboxIf(path, 1, false, "- [ ] one"); err != nil {
		t.Fatalf("the untick must not be stale: %v", err)
	}
	if got, want := read(t, path), "- [ ] one\n"; got != want {
		t.Fatalf("got %q, want %q", got, want)
	}
}

func TestToggleCheckboxIf_MarkerCaseIsNotAStaleLine(t *testing.T) {
	path := writeTemp(t, "- [X] one\n")
	if err := ToggleCheckboxIf(path, 1, false, "- [x] one"); err != nil {
		t.Fatal(err)
	}
	if got, want := read(t, path), "- [ ] one\n"; got != want {
		t.Fatalf("got %q, want %q", got, want)
	}
}

func TestToggleCheckboxIf_DifferentTextIsStillStale(t *testing.T) {
	path := writeTemp(t, "- [ ] two\n")
	if err := ToggleCheckboxIf(path, 1, true, "- [ ] one"); err != ErrStale {
		t.Fatalf("got %v, want ErrStale", err)
	}
}

// The same cases as CASES in TESTS/nvim/toggle_spec.lua: the relay and Neovim
// must accept the same lines. want "" = refused.
var markerCases = []struct {
	line    string
	checked bool
	want    string
}{
	{"1. [ ] a", true, "1. [x] a"},
	{"1) [ ] a", true, "1) [x] a"},
	{"007. [x] a", false, "007. [ ] a"},
	{"123456789. [ ] a", true, "123456789. [x] a"},
	{"> - [ ] a", true, "> - [x] a"},
	{">- [ ] a", true, ">- [x] a"},
	{"> > 1) [x] a", false, "> > 1) [ ] a"},
	{"  >\t> * [X] a", false, "  >\t> * [ ] a"},
	{"\t+ [ ] a", true, "\t+ [x] a"},
	{"-\t[ ] a", true, "-\t[x] a"},
	{"1.  [ ] a", true, "1.  [x] a"},
	{"- [ ]", true, "- [x]"},
	{"1. [ ] Äpfel – [ ] Größe", true, "1. [x] Äpfel – [ ] Größe"},
	{"> - [ ] a\r", true, "> - [x] a\r"},
	{"1. [x] a\r", false, "1. [ ] a\r"},
	{"1234567890. [ ] a", true, ""},
	{"1.[ ] a", true, ""},
	{"-[ ] a", true, ""},
	{"1 [ ] a", true, ""},
	{"a. [ ] a", true, ""},
	{"[ ] a", true, ""},
	{"> [ ] a", true, ""},
	{"- a [ ] b", true, ""},
	{"1. a [ ] b", true, ""},
	{"- [] a", true, ""},
	{"- [y] a", true, ""},
	{"- [  ] a", true, ""},
	{"- 1. [ ] a", true, ""},
	{"- - [ ] a", true, ""},
	{"- > [ ] a", true, ""},
	{"\f- [ ] a", true, ""},
	{"-\v[ ] a", true, ""},
	{"\u00a0- [ ] a", true, ""},
	{"- [ ]\ta", true, "- [x]\ta"},
	{"1. [ ](url)", true, ""},
	{"1. [x]: /u", false, ""},
	{"> - [ ]a", true, ""},
	{"1. a", true, ""},
	{"> quoted", true, ""},
}

func TestToggleCheckbox_AcceptedLines(t *testing.T) {
	for _, c := range markerCases {
		want, refused := c.want, c.want == ""
		if refused {
			want = c.line
		}
		path := writeTemp(t, c.line+"\n")
		err := ToggleCheckbox(path, 1, c.checked)
		if refused && !errors.Is(err, ErrNoTarget) || !refused && err != nil {
			t.Errorf("%q: err = %v, refused: %v", c.line, err, refused)
		}
		if got := read(t, path); got != want+"\n" {
			t.Errorf("%q: got %q, want %q", c.line, got, want+"\n")
		}
	}
}

func TestToggleCheckboxIf_RenderedLineOfOrderedAndQuotedItems(t *testing.T) {
	// Tick and an immediate untick, both against the rendered text.
	for _, line := range []string{"1. [ ] a", "> - [ ] a"} {
		path := writeTemp(t, line+"\n")
		if err := ToggleCheckboxIf(path, 1, true, line); err != nil {
			t.Fatal(err)
		}
		if read(t, path) == line+"\n" {
			t.Errorf("%q was not ticked", line)
		}
		if err := ToggleCheckboxIf(path, 1, false, line); err != nil {
			t.Fatalf("%q: the untick must not be stale: %v", line, err)
		}
		if got := read(t, path); got != line+"\n" {
			t.Errorf("got %q, want %q", got, line+"\n")
		}
	}
}

func TestToggleCheckboxIf_LooksPastAByteOrderMark(t *testing.T) {
	// The browser's text may or may not carry the mark.
	for _, expected := range []string{"1. [ ] a", "\ufeff1. [ ] a"} {
		path := writeTemp(t, "\ufeff1. [ ] a\r\n")
		if err := ToggleCheckboxIf(path, 1, true, expected); err != nil {
			t.Fatal(err)
		}
		if got, want := read(t, path), "\ufeff1. [x] a\r\n"; got != want {
			t.Errorf("got %q, want %q", got, want)
		}
	}
}
