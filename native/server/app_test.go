package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

const tabA, tabB = "app:aaaaaaaa", "app:bbbbbbbb"

// fakeTab keeps what a tab was sent.
type fakeTab struct {
	mu   sync.Mutex
	sent []string
}

func (f *fakeTab) Send(b []byte) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.sent = append(f.sent, string(b))
	return nil
}

// last is the newest value of a control field.
func (f *fakeTab) last(field string) any {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, msg := range slices.Backward(f.sent) {
		if body, ok := strings.CutPrefix(msg, controlMessagePrefix); ok {
			var fields map[string]any
			if json.Unmarshal([]byte(body), &fields) == nil {
				if v, ok := fields[field]; ok {
					return v
				}
			}
		}
	}
	return nil
}

func (f *fakeTab) text() string {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, msg := range slices.Backward(f.sent) {
		if msg == "" || msg[0] > '\x08' {
			return msg
		}
	}
	return ""
}

func (f *fakeTab) doc() string {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, msg := range slices.Backward(f.sent) {
		if path, ok := strings.CutPrefix(msg, docMessagePrefix); ok {
			return filepath.FromSlash(path)
		}
	}
	return ""
}

type appRig struct {
	t    *testing.T
	app  *localApp
	http http.Handler
	dir  string // a true path
	conf string
}

func newAppRig(t *testing.T) *appRig {
	t.Helper()
	dir, err := truePath(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	r := &appRig{t: t, dir: dir, conf: filepath.Join(t.TempDir(), "mdview", "app.json")}
	r.app = newLocalApp(relay.NewRegistry(), testToken, openStore(r.conf))
	r.http = r.app.routes(appPort, http.NotFoundHandler())
	t.Cleanup(func() {
		r.app.mu.Lock()
		defer r.app.mu.Unlock()
		for len(r.app.docs) > 0 {
			r.app.closeDocLocked(r.app.docs[0].id)
		}
	})
	return r
}

func (r *appRig) tab(key string) *fakeTab {
	tab := &fakeTab{}
	r.app.reg.JoinAndSeed(key, tab)
	r.nav(key, "mdview-app:hello")
	return tab
}

func (r *appRig) post(route, body string, query ...string) *httptest.ResponseRecorder {
	q := url.Values{"token": {testToken}}
	for i := 0; i < len(query); i += 2 {
		q.Set(query[i], query[i+1])
	}
	w := httptest.NewRecorder()
	r.http.ServeHTTP(w, httptest.NewRequest(http.MethodPost, route+"?"+q.Encode(), strings.NewReader(body)))
	return w
}

func (r *appRig) nav(key, href string) {
	r.t.Helper()
	if w := r.post("/nav", href, "key", key); w.Code != http.StatusNoContent {
		r.t.Fatalf("nav %q: %d %s", href, w.Code, w.Body)
	}
}

func (r *appRig) open(key, path string)   { r.nav(key, "mdview-app:open:"+url.PathEscape(path)) }
func (r *appRig) folder(key, path string) { r.nav(key, "mdview-app:folder:"+url.PathEscape(path)) }

func eventually(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for end := time.Now().Add(5 * time.Second); time.Now().Before(end); time.Sleep(20 * time.Millisecond) {
		if ok() {
			return
		}
	}
	t.Fatalf("never: %s", what)
}

func TestApp_SeveralFilesStayLive(t *testing.T) {
	r := newAppRig(t)
	one := mustWriteFile(t, r.dir, "one.md", "first")
	two := mustWriteFile(t, r.dir, "two.md", "second")
	a := r.tab(tabA)
	b := r.tab(tabB)
	if start := a.last("app").(map[string]any)["start"]; start != true {
		t.Fatalf("a new tab shows the start page, got %v", start)
	}
	r.open(tabA, one)
	r.open(tabB, two)
	if a.doc() != one || a.text() != "first" || b.doc() != two || b.text() != "second" {
		t.Fatalf("each tab its own file: %q %q, %q %q", a.doc(), a.text(), b.doc(), b.text())
	}
	buffers := a.last("groups").([]any)[0].(map[string]any)["buffers"].([]any)
	if len(buffers) != 2 || buffers[0].(map[string]any)["current"] != true || buffers[1].(map[string]any)["current"] != false {
		t.Fatalf("the bar of tab A: %v", buffers)
	}
	mustWriteFile(t, r.dir, "two.md", "second, changed")
	eventually(t, "the change reaches the tab that shows the file", func() bool { return b.text() == "second, changed" })
	if a.text() != "first" {
		t.Fatalf("the other tab got %q", a.text())
	}
	r.nav(tabB, "mdview-tab:1/1")
	if b.doc() != one || b.text() != "first" {
		t.Fatalf("after the click on the bar: %q %q", b.doc(), b.text())
	}
	r.nav(tabB, "mdview-tab:close:1")
	if a.doc() != two || b.text() != "second, changed" {
		t.Fatalf("after closing it: %q %q", a.doc(), b.text())
	}
}

func TestApp_LinksStayInWhatWasOpened(t *testing.T) {
	r := newAppRig(t)
	here := mustWriteFile(t, r.dir, "notes/here.md", "here")
	next := mustWriteFile(t, r.dir, "notes/sub/next page.md", "next")
	mustWriteFile(t, r.dir, "secret.md", "secret")
	mustWriteFile(t, r.dir, "notes/code.go", "package x")
	a := r.tab(tabA)
	r.open(tabA, here)

	// Only the file was opened, not its folder.
	r.nav(tabA, "sub/next%20page.md")
	if a.doc() != here || !strings.Contains(a.last("notice").(string), errNotOpened.Error()) {
		t.Fatalf("a link out of an opened file: %q, %v", a.doc(), a.last("notice"))
	}
	r.folder(tabA, filepath.Join(r.dir, "notes"))
	r.nav(tabA, "sub/next%20page.md")
	if a.doc() != next || a.text() != "next" {
		t.Fatalf("a link in an opened folder: %q", a.doc())
	}
	r.nav(tabA, here)
	for _, href := range []string{"../secret.md", "../missing.md", filepath.Join(r.dir, "secret.md"), "code.go", "%2e%2e/secret.md"} {
		r.nav(tabA, href)
		if a.doc() != here || a.text() != "here" {
			t.Fatalf("%s led to %q", href, a.doc())
		}
	}
	// What is there or not outside is not told apart.
	r.nav(tabA, "../secret.md")
	there := a.last("notice").(string)
	r.nav(tabA, "../missing.md")
	if missing := a.last("notice").(string); strings.Replace(missing, "missing", "secret", 1) != there {
		t.Fatalf("%q and %q", there, missing)
	}
}

func TestApp_SymlinksDoNotLeadOut(t *testing.T) {
	r := newAppRig(t)
	outside := mustWriteFile(t, r.dir, "outside/secret.md", "- [ ] secret")
	mustWriteFile(t, r.dir, "outside/pic.png", "png")
	here := mustWriteFile(t, r.dir, "in/here.md", "here")
	in := filepath.Join(r.dir, "in")
	for name, target := range map[string]string{"link.md": outside, "dir": filepath.Join(r.dir, "outside")} {
		if err := os.Symlink(target, filepath.Join(in, name)); err != nil {
			t.Skipf("no symlinks here: %v", err)
		}
	}
	a := r.tab(tabA)
	r.folder(tabA, in)
	files := a.last("app").(map[string]any)["folders"].([]any)[0].(map[string]any)["files"].([]any)
	if len(files) != 1 || files[0] != "here.md" {
		t.Fatalf("listed: %v", files)
	}
	r.open(tabA, here)
	for _, href := range []string{"link.md", "dir/secret.md"} {
		r.nav(tabA, href)
		if a.doc() != here {
			t.Fatalf("%s led to %q", href, a.doc())
		}
	}
	get := func(route, path string) int {
		q := url.Values{"token": {testToken}, "key": {tabA}, "path": {path}}
		w := httptest.NewRecorder()
		r.http.ServeHTTP(w, httptest.NewRequest(http.MethodGet, route+"?"+q.Encode(), nil))
		return w.Code
	}
	if code := get("/asset", "dir/pic.png"); code != http.StatusForbidden {
		t.Fatalf("a picture through a link: %d", code)
	}
	if code := get("/preview", "link.md"); code != http.StatusForbidden {
		t.Fatalf("a hover through a link: %d", code)
	}

	// The open file itself becomes a link: neither read nor written.
	if err := os.Remove(here); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, here); err != nil {
		t.Fatal(err)
	}
	if w := r.post("/toggle", "1:1", "key", tabA, "doc", here); w.Code != http.StatusForbidden {
		t.Fatalf("a write through a link: %d", w.Code)
	}
	time.Sleep(700 * time.Millisecond)
	if raw, _ := os.ReadFile(outside); string(raw) != "- [ ] secret" || a.text() != "here" {
		t.Fatalf("file %q, tab %q", raw, a.text())
	}
}

func TestApp_WritesOnlyToOpenDocuments(t *testing.T) {
	r := newAppRig(t)
	doc := mustWriteFile(t, r.dir, "a.md", "- [ ] task\n\ntext\n")
	other := mustWriteFile(t, r.dir, "b.md", "- [ ] other\n")
	r.tab(tabA)
	r.folder(tabA, r.dir)
	r.open(tabA, doc)
	edit := `{"start":3,"end":3,"expected":"text","text":"new text"}`
	if w := r.post("/edit", edit, "key", tabA, "doc", doc); w.Code != http.StatusForbidden {
		t.Fatalf("editing is off at first: %d", w.Code)
	}
	r.nav(tabA, "mdview-set:edit_blocks=true")
	if w := r.post("/edit", edit, "key", tabA, "doc", filepath.ToSlash(doc)); w.Code >= 300 {
		t.Fatalf("edit: %d %s", w.Code, w.Body)
	}
	if w := r.post("/toggle", "1:1", "key", tabA, "doc", doc); w.Code >= 300 {
		t.Fatalf("toggle: %d %s", w.Code, w.Body)
	}
	if raw, _ := os.ReadFile(doc); string(raw) != "- [x] task\n\nnew text\n" {
		t.Fatalf("the file: %q", raw)
	}
	if w := r.post("/edit", edit, "key", tabA, "doc", doc); w.Code != http.StatusConflict {
		t.Fatalf("a stale edit: %d", w.Code)
	}
	for _, q := range [][]string{{"key", tabA, "doc", other}, {"key", tabB, "doc", doc}, {"key", tabA, "doc", doc, "token", "wrong"}} {
		if w := r.post("/toggle", "1:1", q...); w.Code < 400 {
			t.Fatalf("%v was written: %d", q, w.Code)
		}
	}
	if raw, _ := os.ReadFile(other); string(raw) != "- [ ] other\n" {
		t.Fatalf("the file that is not open: %q", raw)
	}
}

func TestApp_ClosingAFolderTakesItsPicturesAway(t *testing.T) {
	r := newAppRig(t)
	doc := mustWriteFile(t, r.dir, "a.md", "![p](p.png)")
	r.tab(tabA)
	r.open(tabA, doc)
	if _, ok := r.app.reg.DocDir(tabA); ok {
		t.Fatal("a file opened alone does not open its folder")
	}
	r.nav(tabA, "mdview-run:folder")
	if _, ok := r.app.reg.DocDir(tabA); !ok {
		t.Fatal("its folder is open now")
	}
	r.nav(tabA, "mdview-app:close-folder:"+url.PathEscape(r.dir))
	if _, ok := r.app.reg.DocDir(tabA); ok {
		t.Fatal("still readable after the folder was closed")
	}
}

func TestApp_SettingsAndRecentAreKept(t *testing.T) {
	r := newAppRig(t)
	doc := mustWriteFile(t, r.dir, "a.md", "x")
	a := r.tab(tabA)
	b := r.tab(tabB)
	r.open(tabA, doc)
	r.nav(tabA, "mdview-set:browser.theme=plain")
	r.nav(tabA, "mdview-set:scheme=dark")
	r.nav(tabA, "mdview-set:browser.zoom=1.5")
	r.nav(tabA, "mdview-set:reveal=true")
	for _, bad := range []string{"browser.theme=evil", "browser.zoom=99", "browser.zoom=NaN", "server_port=1", "edit_blocks=yes", "reset:nope", ""} {
		r.nav(tabA, "mdview-set:"+bad)
	}
	if a.last("theme") != "plain-dark" || b.last("theme") != "plain-dark" || b.last("zoom") != 1.5 {
		t.Fatalf("every tab follows: %v %v", b.last("theme"), b.last("zoom"))
	}
	if runtime.GOOS != "windows" {
		if info, err := os.Stat(r.conf); err != nil || info.Mode().Perm() != 0o600 {
			t.Fatalf("the file is for the user alone: %v %v", info, err)
		}
	}

	again := newLocalApp(relay.NewRegistry(), testToken, openStore(r.conf))
	if again.values.theme() != "plain-dark" || again.values.now["browser.zoom"] != 1.5 || again.values.on("reveal") || again.values.on("edit_blocks") {
		t.Fatalf("after a new start: %v", again.values.now)
	}
	if recent := again.store.recent(); len(recent) != 1 || recent[0].Path != doc {
		t.Fatalf("recent: %v", recent)
	}
	r.nav(tabA, "mdview-set:reset:browser.theme")
	r.nav(tabA, "mdview-run:forget")
	again = newLocalApp(relay.NewRegistry(), testToken, openStore(r.conf))
	if again.values.theme() != "github-dark" || len(again.store.recent()) != 0 {
		t.Fatalf("after the reset: %q %v", again.values.theme(), again.store.recent())
	}
}

func TestApp_BrokenSettingsFileIsNoObstacle(t *testing.T) {
	path := mustWriteFile(t, t.TempDir(), "app.json", `{"settings":{"browser.theme":7`)
	if theme := newAppValues(openStore(path)).theme(); theme != "github" {
		t.Fatalf("theme %q", theme)
	}
	path = mustWriteFile(t, t.TempDir(), "app.json", `{"settings":{"browser.theme":7,"browser.zoom":900,"edit_blocks":"yes","scheme":"dark"}}`)
	if v := newAppValues(openStore(path)); v.theme() != "github-dark" || v.now["browser.zoom"] != 1.0 || v.on("edit_blocks") {
		t.Fatalf("values %v", v.now)
	}
}

func TestApp_TokenOriginAndRoutes(t *testing.T) {
	r := newAppRig(t)
	for _, route := range []string{"/nav", "/open", "/toggle", "/field", "/edit", "/clientlog"} {
		if w := r.post(route, "[]", "token", "wrong", "key", tabA); w.Code != http.StatusForbidden {
			t.Errorf("%s with a wrong token: %d", route, w.Code)
		}
	}
	for _, key := range []string{"", "app:short", "/etc/passwd", "app:aaaaaaaa/../x"} {
		if w := r.post("/nav", "mdview-app:hello", "key", key); w.Code != http.StatusBadRequest {
			t.Errorf("view %q: %d", key, w.Code)
		}
	}
	// The ways in of Neovim do not exist here.
	for _, route := range []string{"/update", "/doc", "/control", "/attach", "/scroll"} {
		if w := r.post(route, "x", "key", tabA); w.Code != http.StatusNotFound {
			t.Errorf("%s: %d", route, w.Code)
		}
	}
	req := httptest.NewRequest(http.MethodGet, "/ws?key="+tabA+"&token="+testToken, nil)
	req.Header.Set("Origin", "http://evil.example")
	w := httptest.NewRecorder()
	r.http.ServeHTTP(w, req)
	if w.Code != http.StatusForbidden {
		t.Errorf("a foreign origin: %d", w.Code)
	}
}

func TestApp_LinkInANewTab(t *testing.T) {
	r := newAppRig(t)
	here := mustWriteFile(t, r.dir, "here.md", "here")
	next := mustWriteFile(t, r.dir, "sub/next.md", "next")
	a := r.tab(tabA)
	r.folder(tabA, r.dir)
	r.open(tabA, here)
	b := &fakeTab{}
	r.app.reg.JoinAndSeed(tabB, b)
	r.nav(tabB, "mdview-app:hello:"+url.QueryEscape(tabA)+":"+url.PathEscape("sub/next.md"))
	if b.doc() != next || a.doc() != here {
		t.Fatalf("new tab %q, old tab %q", b.doc(), a.doc())
	}
}

func TestApp_BarActions(t *testing.T) {
	r := newAppRig(t)
	a := r.tab(tabA)
	for _, name := range []string{"c.md", "a.md", "b.md", "d.md"} {
		r.open(tabA, mustWriteFile(t, r.dir, name, name))
	}
	names := func() string {
		var out []string
		for _, b := range a.last("groups").([]any)[0].(map[string]any)["buffers"].([]any) {
			out = append(out, strings.TrimSuffix(b.(map[string]any)["name"].(string), ".md"))
		}
		return strings.Join(out, "")
	}
	for _, step := range [][2]string{{"do:sort-name:1:1", "abcd"}, {"move:4:2", "dabc"}, {"move:4:0", "abcd"}, {"do:close-right:1:1", "abc"}, {"do:close-left:3:1", "bc"}, {"do:close-others:1:1", "c"}} {
		r.nav(tabA, "mdview-tab:"+step[0])
		if got := names(); got != step[1] {
			t.Fatalf("%s: %q, want %q", step[0], got, step[1])
		}
	}
	if a.text() != "c.md" {
		t.Fatalf("shown: %q", a.text())
	}
	r.nav(tabA, "mdview-tab:close:1")
	if a.last("app").(map[string]any)["start"] != true {
		t.Fatal("with the last file closed the start page comes back")
	}
}

func TestApp_Browse(t *testing.T) {
	r := newAppRig(t)
	mustWriteFile(t, r.dir, "sub/x.md", "")
	mustWriteFile(t, r.dir, "a.md", "")
	mustWriteFile(t, r.dir, "a.go", "")
	mustWriteFile(t, r.dir, ".hidden/y.md", "")
	a := r.tab(tabA)
	r.nav(tabA, "mdview-app:browse:"+url.PathEscape(r.dir))
	got := a.last("browse").(map[string]any)
	if got["dir"] != r.dir || got["parent"] != filepath.Dir(r.dir) || len(got["dirs"].([]any)) != 1 || len(got["files"].([]any)) != 1 {
		t.Fatalf("%v", got)
	}
}

func TestApp_SecondStartHandsOver(t *testing.T) {
	r := newAppRig(t)
	server := httptest.NewServer(r.http)
	defer server.Close()
	u, _ := url.Parse(server.URL)
	var port int
	if err := json.Unmarshal([]byte(u.Port()), &port); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(r.dir, "running.json")
	if _, err := askRunning(file, nil); err == nil {
		t.Fatal("nothing runs yet")
	}
	if err := writeDiscovery(file, discovery{Protocol: appProtocol, Port: port, Token: testToken}); err != nil {
		t.Fatal(err)
	}
	doc := mustWriteFile(t, r.dir, "a.md", "text")
	page, err := askRunning(file, []string{doc, filepath.Join(r.dir, "missing.md")})
	if err != nil {
		t.Fatal(err)
	}
	p, _ := url.Parse(page)
	tab := &fakeTab{}
	r.app.reg.JoinAndSeed(p.Query().Get("key"), tab)
	if tab.doc() != doc || tab.text() != "text" {
		t.Fatalf("the new tab shows %q: %q", tab.doc(), tab.text())
	}
	if w := r.post("/open", `["a.md"]`); w.Code != http.StatusBadRequest {
		t.Fatalf("a relative path: %d", w.Code)
	}
	if err := writeDiscovery(file, discovery{Protocol: appProtocol, Port: port, Token: "old"}); err != nil {
		t.Fatal(err)
	}
	if _, err := askRunning(file, nil); err == nil {
		t.Fatal("an old token must not be taken for a running app")
	}
}

func TestIdle(t *testing.T) {
	t0 := time.Unix(1000, 0)
	i := idle{after: 10 * time.Second, tick: time.Second, since: t0, last: t0}
	at := func(s int, tabs int) bool { return i.step(t0.Add(time.Duration(s)*time.Second), tabs) }
	for s := 1; s < 10; s++ {
		if at(s, 0) {
			t.Fatalf("ended after %d s", s)
		}
	}
	if at(10, 1) || at(11, 0) || at(15, 0) {
		t.Fatal("an open tab keeps it")
	}
	if at(500, 0) {
		t.Fatal("a sleep of the machine is no idle time")
	}
	for s := 501; s < 510; s++ {
		if at(s, 0) {
			t.Fatalf("too early: %d", s)
		}
	}
	if !at(510, 0) {
		t.Fatal("ends once no tab was open for long enough")
	}
}
