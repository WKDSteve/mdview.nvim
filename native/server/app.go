package main

// The local app (`--app`): mdview in the browser with no Neovim behind it.
// Several files and folders in one process, a start page, and the settings.
//
// The page talks to it as it talks to Neovim: it asks through POST /nav and is
// told through control messages (lua/mdview/core/settings.lua and tab_bar.lua
// on the other side). What only exists here has the prefix "mdview-app:".
//
// Every browser tab has a room of its own ("app:<random>") and with it a view:
// the document it shows, or none (the start page).

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
	"github.com/WKDSteve/mdview.nvim/native/server/internal/source"
)

const maxViews = 200

// viewKey is the only form of room the app knows.
var viewKey = regexp.MustCompile(`^app:[0-9a-zA-Z-]{8,64}$`)

type openDoc struct {
	id   int
	path string // a true path
	stop chan struct{}
	text []byte
}

type openFolder struct {
	path      string // a true path
	files     []string
	truncated bool
}

type localApp struct {
	reg   *relay.Registry
	token string
	store *appStore
	quit  func()

	mu      sync.Mutex
	docs    []*openDoc
	nextID  int
	folders []*openFolder
	views   map[string]int // room -> id of the document, 0: the start page
	lastDir string         // of the dialog
	values  *appValues
}

func newLocalApp(reg *relay.Registry, token string, store *appStore) *localApp {
	return &localApp{reg: reg, token: token, store: store, quit: func() {}, views: map[string]int{}, values: newAppValues(store)}
}

// routes is the whole surface of the app. Neovim's own routes are not there.
func (a *localApp) routes(port int, client http.Handler) http.Handler {
	toggles, fields, edits := relay.NewToggleQueue(), relay.NewFieldQueue(), relay.NewEditQueue()
	mux := http.NewServeMux()
	mux.HandleFunc("/health", handleHealth)
	mux.HandleFunc("/asset", a.reading(handleAsset(a.reg, a.token)))
	mux.HandleFunc("/preview", a.reading(handlePreview(a.reg, a.token)))
	mux.HandleFunc("/nav", a.handleNav)
	mux.HandleFunc("/open", a.handleOpen)
	mux.HandleFunc("/toggle", a.writeBack("sync_checkboxes", func(key, path string) http.HandlerFunc {
		return handleToggle(toggles, key, path, a.token)
	}))
	mux.HandleFunc("/field", a.writeBack("sync_fields", func(key, path string) http.HandlerFunc {
		return handleField(fields, key, path, a.token)
	}))
	mux.HandleFunc("/edit", a.writeBack("edit_blocks", func(key, path string) http.HandlerFunc {
		return handleEdit(edits, key, path, a.token, true)
	}))
	mux.HandleFunc("/clientlog", handleClientLog(a.token))
	mux.HandleFunc("/ws", handleWS(a.reg, a.token, port))
	mux.Handle("/", client)
	return mux
}

// reading refuses a file next to the document once its folder leads somewhere
// else than when it was opened.
func (a *localApp) reading(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if dir, ok := a.reg.DocDir(r.URL.Query().Get("key")); ok && unchanged(dir) != nil {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		next(w, r)
	}
}

// writeBack finds the file a write is for: the document named in `doc`, which
// must be open, else the one the tab shows. It is refused while its setting is off.
func (a *localApp) writeBack(setting string, handler func(key, path string) http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
			return
		}
		q := r.URL.Query()
		if !relay.ValidToken(a.token, q.Get("token")) {
			http.Error(w, "forbidden", http.StatusForbidden)
			return
		}
		key := q.Get("key")
		a.mu.Lock()
		shown, known := a.views[key]
		doc := a.docLocked(shown)
		if name := q.Get("doc"); name != "" {
			doc = a.byPathLocked(filepath.FromSlash(name))
		}
		on := a.values.on(setting)
		a.mu.Unlock()
		if !known || doc == nil {
			http.Error(w, "no such document", http.StatusNotFound)
			return
		}
		if !on {
			http.Error(w, "switched off in the options", http.StatusForbidden)
			return
		}
		if err := unchanged(doc.path); err != nil {
			http.Error(w, "the file "+plainError(err), http.StatusForbidden)
			return
		}
		handler(key, doc.path)(w, r)
	}
}

func (a *localApp) docLocked(id int) *openDoc {
	for _, d := range a.docs {
		if d.id == id {
			return d
		}
	}
	return nil
}

func (a *localApp) byPathLocked(path string) *openDoc {
	for _, d := range a.docs {
		if d.path == path {
			return d
		}
	}
	return nil
}

func (a *localApp) rootsLocked() []string {
	roots := make([]string, len(a.folders))
	for i, f := range a.folders {
		roots[i] = f.path
	}
	return roots
}

// ---- telling the tabs ---------------------------------------------------------

func (a *localApp) tell(key string, fields map[string]any) {
	body, err := json.Marshal(fields)
	if err != nil {
		return
	}
	a.reg.BroadcastEphemeral(key, append([]byte(controlMessagePrefix), body...))
}

func (a *localApp) notice(key, text string) {
	a.tell(key, map[string]any{"notice": text, "noticeKind": "warn"})
}

type bufferEntry struct {
	ID      int    `json:"id"`
	Name    string `json:"name"`
	MD      bool   `json:"md"`
	Current bool   `json:"current"`
}

type folderEntry struct {
	Path      string   `json:"path"`
	Files     []string `json:"files"`
	Truncated bool     `json:"truncated"`
}

type docEntry struct {
	ID   int    `json:"id"`
	Path string `json:"path"`
}

// stateLocked is what the bar, the Files panel and the start page show.
func (a *localApp) stateLocked(key string) map[string]any {
	shown := a.views[key]
	names := map[string]int{}
	for _, d := range a.docs {
		names[filepath.Base(d.path)]++
	}
	buffers := []bufferEntry{}
	for _, d := range a.docs {
		name := filepath.Base(d.path)
		if names[name] > 1 {
			name = filepath.Base(filepath.Dir(d.path)) + "/" + name
		}
		buffers = append(buffers, bufferEntry{ID: d.id, Name: name, MD: true, Current: d.id == shown})
	}
	docs := []docEntry{}
	for _, d := range a.docs {
		docs = append(docs, docEntry{ID: d.id, Path: d.path})
	}
	folders := []folderEntry{}
	for _, f := range a.folders {
		files := f.files
		if files == nil {
			files = []string{}
		}
		folders = append(folders, folderEntry{Path: f.path, Files: files, Truncated: f.truncated})
	}
	recent := a.store.recent()
	if recent == nil {
		recent = []recentItem{}
	}
	return map[string]any{
		"groups": []any{map[string]any{"id": 1, "nr": 1, "current": true, "buffers": buffers}},
		"app":    map[string]any{"start": shown == 0, "recent": recent, "folders": folders, "docs": docs},
	}
}

func (a *localApp) tellAllLocked() {
	for key := range a.views {
		a.tell(key, a.stateLocked(key))
	}
}

// showLocked puts document id (0: the start page) into the tab.
func (a *localApp) showLocked(key string, id int) {
	a.views[key] = id
	a.reg.Clear(key)
	if d := a.docLocked(id); d != nil {
		if inRoots(a.rootsLocked(), d.path) {
			a.reg.SetDocDir(key, filepath.Dir(d.path))
		}
		a.reg.BroadcastDoc(key, append([]byte(docMessagePrefix), filepath.ToSlash(d.path)...))
		a.reg.Broadcast(key, d.text)
	}
}

// fileFeed is where the watcher of one document puts what it read.
type fileFeed struct {
	app *localApp
	doc *openDoc
}

func (f fileFeed) Broadcast(_ string, payload []byte) []error {
	a := f.app
	a.mu.Lock()
	defer a.mu.Unlock()
	f.doc.text = payload
	for key, id := range a.views {
		if id == f.doc.id {
			a.reg.Broadcast(key, payload)
		}
	}
	return nil
}

// ---- opening and closing --------------------------------------------------------

// openFile opens a document. Chosen by the person it may be anywhere; else
// (a link, Back and Forward) only what is open or in an opened folder.
func (a *localApp) openFile(path string, chosen bool) (int, error) {
	real, err := truePath(path)
	if err != nil {
		// A link must not tell what exists outside the opened folders.
		if !chosen && !a.mayRead(filepath.Clean(path)) {
			return 0, errNotOpened
		}
		return 0, err
	}
	if !chosen && !a.mayRead(real) {
		return 0, errNotOpened
	}
	info, err := os.Stat(real)
	if err != nil {
		return 0, err
	}
	if !info.Mode().IsRegular() || !isDocument(real) {
		return 0, errNotText
	}
	// Read before it is shown, so that no tab shows its name over another text.
	text, err := source.Read(real)
	if err != nil {
		return 0, err
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	d := a.byPathLocked(real)
	if d == nil {
		a.nextID++
		d = &openDoc{id: a.nextID, path: real, text: text, stop: make(chan struct{})}
		a.docs = append(a.docs, d)
		go source.WatchIf(fileFeed{a, d}, real, real, source.DefaultInterval, d.stop, unchanged)
	}
	a.kept(a.store.opened(recentItem{Path: real}))
	return d.id, nil
}

func (a *localApp) mayRead(path string) bool {
	a.mu.Lock()
	defer a.mu.Unlock()
	return a.byPathLocked(path) != nil || inRoots(a.rootsLocked(), path)
}

func (a *localApp) openFolder(path string) error {
	real, err := truePath(path)
	if err != nil {
		return err
	}
	if _, err := os.ReadDir(real); err != nil {
		return err
	}
	files, truncated := folderFiles(real)
	a.mu.Lock()
	defer a.mu.Unlock()
	i := slices.IndexFunc(a.folders, func(f *openFolder) bool { return f.path == real })
	if i < 0 {
		i = len(a.folders)
		a.folders = append(a.folders, &openFolder{path: real})
	}
	a.folders[i].files, a.folders[i].truncated = files, truncated
	a.kept(a.store.opened(recentItem{Path: real, Folder: true}))
	a.regrantLocked()
	return nil
}

func (a *localApp) closeFolderLocked(path string) {
	a.folders = slices.DeleteFunc(a.folders, func(f *openFolder) bool { return f.path == path })
	a.regrantLocked()
}

// regrantLocked shows every document anew after the opened folders changed:
// its pictures are read only from an opened folder.
func (a *localApp) regrantLocked() {
	for key, id := range a.views {
		if id != 0 {
			a.showLocked(key, id)
		}
	}
}

func (a *localApp) closeDocLocked(id int) {
	i := slices.IndexFunc(a.docs, func(d *openDoc) bool { return d.id == id })
	if i < 0 {
		return
	}
	close(a.docs[i].stop)
	a.docs = slices.Delete(a.docs, i, i+1)
	next := 0
	if len(a.docs) > 0 {
		next = a.docs[max(0, i-1)].id
	}
	for key, shown := range a.views {
		if shown == id {
			a.showLocked(key, next)
		}
	}
}

func (a *localApp) moveLocked(id, before int) {
	i := slices.IndexFunc(a.docs, func(d *openDoc) bool { return d.id == id })
	if i < 0 || id == before {
		return
	}
	d := a.docs[i]
	a.docs = slices.Delete(a.docs, i, i+1)
	at := slices.IndexFunc(a.docs, func(d *openDoc) bool { return d.id == before })
	if at < 0 {
		at = len(a.docs)
	}
	a.docs = slices.Insert(a.docs, at, d)
}

func (a *localApp) rescan() {
	a.mu.Lock()
	roots := a.rootsLocked()
	a.mu.Unlock()
	for _, root := range roots {
		files, truncated := folderFiles(root)
		a.mu.Lock()
		for _, f := range a.folders {
			if f.path == root {
				f.files, f.truncated = files, truncated
			}
		}
		a.mu.Unlock()
	}
}

func (a *localApp) kept(err error) {
	if err != nil {
		fmt.Printf("[app] could not save %s: %v\n", a.store.path, err)
	}
}

// ---- what the page asks -----------------------------------------------------------

func (a *localApp) handleNav(w http.ResponseWriter, r *http.Request) {
	q := r.URL.Query()
	if !relay.ValidToken(a.token, q.Get("token")) {
		http.Error(w, "forbidden", http.StatusForbidden)
		return
	}
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	key := q.Get("key")
	if !viewKey.MatchString(key) {
		http.Error(w, "no such view", http.StatusBadRequest)
		return
	}
	body, err := io.ReadAll(io.LimitReader(r.Body, maxNavHrefBytes+1))
	if err != nil || len(body) > maxNavHrefBytes {
		http.Error(w, "bad request body", http.StatusBadRequest)
		return
	}
	// Answered before it is done: "quit" ends the process.
	w.WriteHeader(http.StatusNoContent)
	a.ask(key, strings.TrimSpace(string(body)))
}

func (a *localApp) ask(key, href string) {
	a.mu.Lock()
	if _, known := a.views[key]; !known {
		a.pruneViewsLocked()
		a.views[key] = 0
	}
	a.mu.Unlock()

	if what, ok := strings.CutPrefix(href, "mdview-app:"); ok {
		a.askApp(key, what)
	} else if what, ok := strings.CutPrefix(href, "mdview-tab:"); ok {
		a.askTab(key, what)
	} else if what, ok := strings.CutPrefix(href, "mdview-set:"); ok {
		a.askSet(key, what)
	} else if what, ok := strings.CutPrefix(href, "mdview-run:"); ok {
		a.askRun(key, what)
	} else if !strings.HasPrefix(href, "mdview-") {
		a.follow(key, href)
	}
}

// pruneViewsLocked drops the views of closed tabs once there are many. (Not at
// once: a reload leaves its room for a moment.)
func (a *localApp) pruneViewsLocked() {
	if len(a.views) < maxViews {
		return
	}
	rooms := a.reg.TabRooms()
	for key := range a.views {
		if !slices.Contains(rooms, key) {
			delete(a.views, key)
			a.reg.Clear(key)
		}
	}
}

func (a *localApp) askApp(key, what string) {
	verb, arg, _ := strings.Cut(what, ":")
	if verb != "hello" {
		if text, err := url.PathUnescape(arg); err == nil {
			arg = text
		}
	}
	switch verb {
	case "hello":
		a.hello(key, arg)
	case "browse":
		a.browse(key, arg)
	case "open":
		a.openInto(key, fromPerson(arg), true)
	case "folder":
		if err := a.openFolder(fromPerson(arg)); err != nil {
			a.notice(key, fmt.Sprintf("The folder was not opened: %s", plainError(err)))
			return
		}
		a.tellAll()
	case "close-folder":
		a.mu.Lock()
		a.closeFolderLocked(arg)
		a.tellAllLocked()
		a.mu.Unlock()
	}
}

// hello: a tab opened or was loaded again. arg is empty or, for a link opened
// in a new tab, "<view it was in>:<link>", both percent-encoded.
func (a *localApp) hello(key, arg string) {
	from, link, linked := strings.Cut(arg, ":")
	from, _ = url.PathUnescape(from)
	link, _ = url.PathUnescape(link)
	a.rescan()
	a.mu.Lock()
	if id, ok := a.views[from]; linked && ok && a.views[key] == 0 {
		a.views[key] = id
	}
	a.tell(key, a.values.controls())
	a.tell(key, map[string]any{"settings": a.values.lists()})
	a.mu.Unlock()
	if linked && link != "" {
		a.follow(key, link)
		return
	}
	a.mu.Lock()
	a.tell(key, a.stateLocked(key))
	a.mu.Unlock()
}

func (a *localApp) tellAll() {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.tellAllLocked()
}

func (a *localApp) openInto(key, path string, chosen bool) {
	id, err := a.openFile(path, chosen)
	a.mu.Lock()
	defer a.mu.Unlock()
	if err != nil {
		a.notice(key, fmt.Sprintf("%s was not opened: %s", filepath.Base(path), plainError(err)))
		// (A tab opened for a link still shows something.)
		a.showLocked(key, a.views[key])
		a.tell(key, a.stateLocked(key))
		return
	}
	a.showLocked(key, id)
	a.tellAllLocked()
}

// follow opens what a link of the document (or Back and Forward) names.
func (a *localApp) follow(key, href string) {
	target := href
	if text, err := url.PathUnescape(href); err == nil {
		target = text
	}
	target = filepath.FromSlash(target)
	if !filepath.IsAbs(target) {
		a.mu.Lock()
		d := a.docLocked(a.views[key])
		a.mu.Unlock()
		if d == nil {
			return
		}
		target = filepath.Join(filepath.Dir(d.path), target)
	}
	a.openInto(key, target, false)
}

func (a *localApp) browse(key, dir string) {
	a.mu.Lock()
	if dir == "" {
		dir = a.lastDir
		if dir == "" && len(a.folders) > 0 {
			dir = a.folders[0].path
		}
	}
	a.mu.Unlock()
	if dir == "" {
		dir = "~"
	}
	found, err := browseFolder(fromPerson(dir))
	if err != nil {
		a.notice(key, fmt.Sprintf("%s: %s", dir, plainError(err)))
		return
	}
	a.mu.Lock()
	a.lastDir = found.Dir
	a.mu.Unlock()
	a.tell(key, map[string]any{"browse": found})
}

// askTab answers the group bar (src/client/render/tabBar.ts).
func (a *localApp) askTab(key, what string) {
	switch what {
	case "files":
		a.browse(key, "")
		return
	case "sync":
		a.rescan()
		a.tellAll()
		return
	case "refresh":
		a.hello(key, "")
		return
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	verb, rest, _ := strings.Cut(what, ":")
	switch verb {
	case "close", "discard":
		id, _ := strconv.Atoi(rest)
		a.closeDocLocked(id)
	case "move":
		buf, more, _ := strings.Cut(rest, ":")
		before, _, _ := strings.Cut(more, ":")
		id, _ := strconv.Atoi(buf)
		at, _ := strconv.Atoi(before)
		a.moveLocked(id, at)
	case "do":
		a.barActionLocked(rest)
	default:
		_, buf, ok := strings.Cut(what, "/")
		id, err := strconv.Atoi(buf)
		if !ok || err != nil || a.docLocked(id) == nil {
			return
		}
		a.showLocked(key, id)
		a.tell(key, a.stateLocked(key))
		return
	}
	a.tellAllLocked()
}

// barActionLocked answers the right-click menu of the bar: "<action>:<id>:<tab>".
func (a *localApp) barActionLocked(what string) {
	action, rest, _ := strings.Cut(what, ":")
	buf, _, _ := strings.Cut(rest, ":")
	id, _ := strconv.Atoi(buf)
	at := slices.IndexFunc(a.docs, func(d *openDoc) bool { return d.id == id })
	if at < 0 {
		return
	}
	if action == "sort-name" {
		slices.SortStableFunc(a.docs, func(x, y *openDoc) int {
			return strings.Compare(strings.ToLower(filepath.Base(x.path)), strings.ToLower(filepath.Base(y.path)))
		})
		return
	}
	var gone []int
	for i, d := range a.docs {
		if action == "close-others" && i != at || action == "close-left" && i < at || action == "close-right" && i > at {
			gone = append(gone, d.id)
		}
	}
	// A tab that shows one of them gets the one that was clicked.
	for key, shown := range a.views {
		if slices.Contains(gone, shown) {
			a.showLocked(key, id)
		}
	}
	for _, other := range gone {
		a.closeDocLocked(other)
	}
}

func (a *localApp) askSet(key, what string) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if what != "list" {
		if s, value, ok := a.values.splitSet(what); ok {
			a.kept(a.values.set(s, value))
			for view := range a.views {
				a.tell(view, a.values.control(s))
			}
		}
	}
	// Also after a refusal: a switch of the page that moved goes back.
	lists := map[string]any{"settings": a.values.lists()}
	for view := range a.views {
		if what != "list" || view == key {
			a.tell(view, lists)
		}
	}
}

func (a *localApp) askRun(key, id string) {
	switch id {
	case "folder":
		a.mu.Lock()
		d := a.docLocked(a.views[key])
		a.mu.Unlock()
		if d == nil {
			a.notice(key, "No document is open")
			return
		}
		if err := a.openFolder(filepath.Dir(d.path)); err != nil {
			a.notice(key, fmt.Sprintf("The folder was not opened: %s", plainError(err)))
			return
		}
		a.tellAll()
	case "forget":
		a.kept(a.store.forget())
		a.tellAll()
	case "quit":
		a.reg.BroadcastAllEphemeral([]byte(closeMessagePrefix))
		a.quit()
	}
}

// ---- starting it -------------------------------------------------------------------

// openPaths opens what the command line names and answers the view to show, a
// new one that the next tab takes.
func (a *localApp) openPaths(paths []string) (key string, problems []string) {
	random, err := relay.GenerateToken()
	if err != nil {
		return "", []string{err.Error()}
	}
	key = "app:" + random[:32]
	shown := 0
	for _, path := range paths {
		info, err := os.Stat(path)
		if err == nil && info.IsDir() {
			err = a.openFolder(path)
		} else if err == nil {
			var id int
			if id, err = a.openFile(path, true); err == nil {
				shown = id
			}
		}
		if err != nil {
			problems = append(problems, fmt.Sprintf("%s: %s", path, plainError(err)))
		}
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	a.pruneViewsLocked()
	a.showLocked(key, shown)
	a.tellAllLocked()
	return key, problems
}

func (a *localApp) pageURL(port int, key string) string {
	a.mu.Lock()
	defer a.mu.Unlock()
	hl, _ := a.values.now["browser.highlighter"].(string)
	q := url.Values{"app": {"1"}, "key": {key}, "token": {a.token}, "theme": {a.values.theme()}, "hl": {hl}}
	return fmt.Sprintf("http://localhost:%d/?%s", port, q.Encode())
}

type openAnswer struct {
	Key      string   `json:"key"`
	Problems []string `json:"problems,omitempty"`
}

// handleOpen is how a second start hands over what it was asked to open
// (app_start.go): it knows the token from the discovery file.
func (a *localApp) handleOpen(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	if !relay.ValidToken(a.token, r.URL.Query().Get("token")) {
		http.Error(w, "forbidden", http.StatusForbidden)
		return
	}
	var paths []string
	if err := json.NewDecoder(io.LimitReader(r.Body, maxToldPaths)).Decode(&paths); err != nil {
		http.Error(w, "invalid list of paths", http.StatusBadRequest)
		return
	}
	for _, path := range paths {
		if !filepath.IsAbs(path) {
			http.Error(w, "absolute paths only", http.StatusBadRequest)
			return
		}
	}
	key, problems := a.openPaths(paths)
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	_ = json.NewEncoder(w).Encode(openAnswer{Key: key, Problems: problems})
}

const maxToldPaths = 1 << 20

// idle ends the app once no tab has been open for a while.
type idle struct {
	after time.Duration
	tick  time.Duration
	since time.Time
	last  time.Time
}

func (i *idle) step(now time.Time, tabs int) bool {
	// After a sleep of the machine the browser needs a moment to come back.
	slept := now.Sub(i.last) > 5*i.tick
	i.last = now
	if tabs > 0 || slept {
		i.since = now
		return false
	}
	return now.Sub(i.since) >= i.after
}
