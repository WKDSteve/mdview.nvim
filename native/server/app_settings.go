package main

// The settings of the page when no Neovim answers it: the ones of
// lua/mdview/core/settings.lua that need none, under the same names, so the
// page shows them the same way. Each says which control fields change a tab.

import (
	"math"
	"slices"
	"strconv"
	"strings"
)

type appSetting struct {
	ID     string   `json:"id"`
	Group  string   `json:"group"`
	Label  string   `json:"label"`
	Hint   string   `json:"hint,omitempty"`
	Kind   string   `json:"kind"`
	Values []string `json:"values,omitempty"`
	Min    float64  `json:"min,omitempty"`
	Max    float64  `json:"max,omitempty"`
	Step   float64  `json:"step,omitempty"`
	// What the page shows now.
	Value   any  `json:"value"`
	Changed bool `json:"changed,omitempty"`

	initial any
	field   string
	// Not kept for the next start.
	session bool
}

type appAction struct {
	ID    string `json:"id"`
	Group string `json:"group"`
	Label string `json:"label"`
}

var appSettings = []appSetting{
	{ID: "browser.theme", Group: "appearance", Label: "Style", Hint: "How the document looks", Kind: "choice",
		Values: []string{"github", "dark-dimmed", "plain", "tokyonight", "catppuccin"}, initial: "github", field: "theme"},
	{ID: "scheme", Group: "appearance", Label: "Light or dark", Kind: "choice",
		Values: []string{"system", "light", "dark"}, initial: "system", field: "theme"},
	{ID: "browser.zoom", Group: "appearance", Label: "Text size", Kind: "number",
		Min: 0.5, Max: 3, Step: 0.1, initial: 1.0, field: "zoom"},
	{ID: "browser.highlighter", Group: "appearance", Label: "Colors in code", Hint: "shiki is exact and heavier", Kind: "choice",
		Values: []string{"hljs", "shiki", "none"}, initial: "hljs", field: "highlighter"},
	{ID: "browser.images", Group: "reading", Label: "Pictures", Hint: "Only from folders you opened", Kind: "choice",
		Values: []string{"inline", "collapsed", "off"}, initial: "inline", field: "images"},
	{ID: "browser.preserve_blank_lines", Group: "reading", Label: "Keep blank lines", Kind: "switch", initial: false, field: "blankLines"},
	{ID: "reveal", Group: "reading", Label: "Show private blocks", Kind: "switch", initial: false, field: "reveal", session: true},
	{ID: "browser.external_links", Group: "reading", Label: "Web links open in", Kind: "choice",
		Values: []string{"new_tab", "same_tab"}, initial: "new_tab", field: "externalLinks"},
	{ID: "browser.link_click", Group: "reading", Label: "Linked documents open in", Kind: "choice",
		Values: []string{"same_tab", "new_tab"}, initial: "same_tab", field: "linkClick"},
	{ID: "edit_blocks", Group: "writing", Label: "Edit in the page", Hint: "Click a block to change its Markdown; saved at once",
		Kind: "switch", initial: false, field: "editBlocks"},
	{ID: "sync_checkboxes", Group: "writing", Label: "Tick boxes in the page", Kind: "switch", initial: true, field: "syncCheckboxes"},
	{ID: "sync_fields", Group: "writing", Label: "Fill in fields in the page", Kind: "switch", initial: true, field: "syncFields"},
}

var appActions = []appAction{
	{ID: "folder", Group: "files", Label: "Open the folder of this document"},
	{ID: "forget", Group: "files", Label: "Forget the recent files"},
	{ID: "quit", Group: "session", Label: "Stop mdview"},
}

func findSetting(id string) *appSetting {
	i := slices.IndexFunc(appSettings, func(s appSetting) bool { return s.ID == id })
	if i < 0 {
		return nil
	}
	return &appSettings[i]
}

// parse reads a value the page sent; false when the setting does not take it.
func (s *appSetting) parse(raw string) (any, bool) {
	switch s.Kind {
	case "switch":
		return raw == "true", raw == "true" || raw == "false"
	case "number":
		n, err := strconv.ParseFloat(raw, 64)
		return n, err == nil && !math.IsNaN(n) && n >= s.Min && n <= s.Max
	default:
		return raw, slices.Contains(s.Values, raw)
	}
}

// accepts checks a value read from the disk.
func (s *appSetting) accepts(value any) bool {
	switch v := value.(type) {
	case bool:
		return s.Kind == "switch"
	case float64:
		return s.Kind == "number" && v >= s.Min && v <= s.Max
	case string:
		return s.Kind == "choice" && slices.Contains(s.Values, v)
	}
	return false
}

// appValues holds what is set now.
type appValues struct {
	store *appStore
	now   map[string]any
}

func newAppValues(store *appStore) *appValues {
	v := &appValues{store: store, now: map[string]any{}}
	for i := range appSettings {
		s := &appSettings[i]
		v.now[s.ID] = s.initial
		if kept, ok := store.setting(s.ID); ok && !s.session && s.accepts(kept) {
			v.now[s.ID] = kept
		}
	}
	return v
}

func (v *appValues) on(id string) bool { return v.now[id] == true }

// theme is the value of `?theme=`: a style and, unless the system decides, -light or -dark.
func (v *appValues) theme() string {
	style, _ := v.now["browser.theme"].(string)
	scheme, _ := v.now["scheme"].(string)
	if scheme == "system" {
		return style
	}
	return style + "-" + scheme
}

func (v *appValues) control(s *appSetting) map[string]any {
	if s.field == "theme" {
		return map[string]any{"theme": v.theme()}
	}
	return map[string]any{s.field: v.now[s.ID]}
}

// controls is every field at once, for a tab that just opened.
func (v *appValues) controls() map[string]any {
	out := map[string]any{}
	for i := range appSettings {
		for field, value := range v.control(&appSettings[i]) {
			out[field] = value
		}
	}
	return out
}

func (v *appValues) set(s *appSetting, value any) error {
	v.now[s.ID] = value
	if s.session {
		return nil
	}
	if value == s.initial {
		value = nil
	}
	return v.store.keep(s.ID, value)
}

// lists is the control field `settings`.
func (v *appValues) lists() map[string]any {
	items := slices.Clone(appSettings)
	for i := range items {
		items[i].Value = v.now[items[i].ID]
		items[i].Changed = items[i].Value != items[i].initial
	}
	return map[string]any{"items": items, "actions": appActions, "locked": []any{}}
}

// splitSet reads "<id>=<value>" or "reset:<id>".
func (v *appValues) splitSet(what string) (*appSetting, any, bool) {
	if id, ok := strings.CutPrefix(what, "reset:"); ok {
		s := findSetting(id)
		if s == nil {
			return nil, nil, false
		}
		return s, s.initial, true
	}
	id, raw, _ := strings.Cut(what, "=")
	s := findSetting(id)
	if s == nil {
		return nil, nil, false
	}
	value, ok := s.parse(raw)
	return s, value, ok
}
