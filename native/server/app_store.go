package main

// What the local app keeps between two starts: the settings changed in the
// page and what was opened last, in <user config>/mdview/app.json.

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sync"
)

const maxRecent = 12

type recentItem struct {
	Path   string `json:"path"`
	Folder bool   `json:"folder,omitempty"`
}

type appStore struct {
	mu   sync.Mutex
	path string // "" keeps nothing on disk
	data struct {
		Settings map[string]any `json:"settings,omitempty"`
		Recent   []recentItem   `json:"recent,omitempty"`
	}
}

func openStore(path string) *appStore {
	s := &appStore{path: path}
	if path != "" {
		if raw, err := os.ReadFile(path); err == nil && json.Unmarshal(raw, &s.data) != nil {
			s.data.Settings, s.data.Recent = nil, nil
		}
	}
	if s.data.Settings == nil {
		s.data.Settings = map[string]any{}
	}
	return s
}

func (s *appStore) setting(id string) (any, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	v, ok := s.data.Settings[id]
	return v, ok
}

// keep stores the value of a setting; nil takes it out.
func (s *appStore) keep(id string, value any) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if value == nil {
		delete(s.data.Settings, id)
	} else {
		s.data.Settings[id] = value
	}
	return s.saveLocked()
}

func (s *appStore) recent() []recentItem {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]recentItem(nil), s.data.Recent...)
}

func (s *appStore) opened(item recentItem) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	list := []recentItem{item}
	for _, old := range s.data.Recent {
		if old.Path != item.Path && len(list) < maxRecent {
			list = append(list, old)
		}
	}
	s.data.Recent = list
	return s.saveLocked()
}

func (s *appStore) forget() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data.Recent = nil
	return s.saveLocked()
}

func (s *appStore) saveLocked() error {
	if s.path == "" {
		return nil
	}
	raw, err := json.MarshalIndent(s.data, "", "  ")
	if err != nil {
		return err
	}
	return writePrivate(s.path, raw)
}

// writePrivate replaces path in one step, readable by the user only.
func writePrivate(path string, data []byte) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	// Created with mode 0600 by os.CreateTemp.
	tmp, err := os.CreateTemp(dir, filepath.Base(path)+".*")
	if err != nil {
		return err
	}
	_, err = tmp.Write(data)
	if cerr := tmp.Close(); err == nil {
		err = cerr
	}
	if err == nil {
		err = os.Rename(tmp.Name(), path)
	}
	if err != nil {
		_ = os.Remove(tmp.Name())
	}
	return err
}
