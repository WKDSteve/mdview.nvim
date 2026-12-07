package relay

import "sync"

// CursorHint is the last place clicked in a preview: where Neovim should put
// its cursor. Line is 1-based, Col a 0-based byte column.
type CursorHint struct {
	Key  string `json:"key"`
	Doc  string `json:"doc,omitempty"`
	Line int    `json:"line"`
	Col  int    `json:"col"`
}

// CursorBox holds the latest click only (a later one supersedes it).
type CursorBox struct {
	mu   sync.Mutex
	hint *CursorHint
}

func NewCursorBox() *CursorBox {
	return &CursorBox{}
}

func (b *CursorBox) Set(h CursorHint) {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.hint = &h
}

// TakeFor returns and clears the pending click when mine accepts its room (nil:
// any), and leaves it for its owner otherwise.
func (b *CursorBox) TakeFor(mine func(key string) bool) *CursorHint {
	b.mu.Lock()
	defer b.mu.Unlock()
	h := b.hint
	if h == nil || (mine != nil && !mine(h.Key)) {
		return nil
	}
	b.hint = nil
	return h
}
