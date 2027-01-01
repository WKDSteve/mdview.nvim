package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"path/filepath"
	"sync"
	"syscall"
	"time"

	"github.com/WKDSteve/mdview.nvim/native/server/internal/relay"
)

// Clear of the relay (43219), the standalone preview (43319) and Vite.
const appPort = 43419

// appProtocol: what a second start and a running app must agree on.
const appProtocol = 1

type appOptions struct {
	paths  []string
	port   int
	dir    string // "" is <user config>/mdview
	open   bool
	idle   time.Duration
	client http.Handler
}

// runApp serves the local app, or hands over to the one that already runs.
func runApp(o appOptions) error {
	if o.dir == "" {
		base, err := os.UserConfigDir()
		if err != nil {
			return err
		}
		o.dir = filepath.Join(base, "mdview")
	}
	for i, path := range o.paths {
		abs, err := filepath.Abs(path)
		if err != nil {
			return err
		}
		o.paths[i] = abs
	}
	running := filepath.Join(o.dir, "running.json")
	if page, err := askRunning(running, o.paths); err == nil {
		fmt.Printf("already running: %s\n", page)
		return show(o.open, page)
	}

	token, err := relay.GenerateToken()
	if err != nil {
		return err
	}
	port, err := relay.FindFreePort(o.port)
	if err != nil {
		return err
	}
	listener, err := listenAndAnnounce(fmt.Sprintf("127.0.0.1:%d", port), port, os.Stdout)
	if err != nil {
		return err
	}
	wsSendTimeout = 10 * time.Second
	registry := relay.NewRegistry()
	app := newLocalApp(registry, token, openStore(filepath.Join(o.dir, "app.json")))
	done := make(chan struct{})
	var once sync.Once
	// A moment for the last message to reach the tabs.
	app.quit = func() { once.Do(func() { time.AfterFunc(300*time.Millisecond, func() { close(done) }) }) }

	go func() {
		if err := http.Serve(listener, app.routes(port, o.client)); err != nil {
			log.Fatalf("server error: %v", err)
		}
	}()
	if err := writeDiscovery(running, discovery{Protocol: appProtocol, Port: port, Token: token, PID: os.Getpid()}); err != nil {
		fmt.Printf("[app] a second start will not find this one: %v\n", err)
	}
	defer removeDiscovery(running, token)

	key, problems := app.openPaths(o.paths)
	for _, p := range problems {
		fmt.Printf("[app] not opened: %s\n", p)
	}
	page := app.pageURL(port, key)
	fmt.Printf("preview: %s\n", page)
	if err := show(o.open, page); err != nil {
		fmt.Printf("[app] %v: open the address above yourself\n", err)
	}

	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	watch := idle{after: o.idle, tick: time.Second, since: time.Now(), last: time.Now()}
	ticker := time.NewTicker(watch.tick)
	defer ticker.Stop()
	for {
		select {
		case <-done:
			return nil
		case <-stop:
			registry.BroadcastAllEphemeral([]byte(closeMessagePrefix))
			return nil
		case now := <-ticker.C:
			if watch.step(now, registry.Tabs()) {
				fmt.Println("[app] no tab is open any more, exiting")
				return nil
			}
		}
	}
}

func show(open bool, page string) error {
	if !open {
		return nil
	}
	return openBrowser(page)
}

// askRunning hands paths to the app named in the discovery file and answers
// the address of a new tab there.
func askRunning(file string, paths []string) (string, error) {
	raw, err := os.ReadFile(file)
	if err != nil {
		return "", err
	}
	var d discovery
	if err := json.Unmarshal(raw, &d); err != nil {
		return "", err
	}
	if d.Protocol != appProtocol || d.Port < 1 || d.Port > 65535 || d.Token == "" {
		return "", errors.New("not a running app")
	}
	if paths == nil {
		paths = []string{}
	}
	body, err := json.Marshal(paths)
	if err != nil {
		return "", err
	}
	// Never through a proxy: the address is this machine.
	client := http.Client{Timeout: 5 * time.Second, Transport: &http.Transport{}}
	resp, err := client.Post(
		fmt.Sprintf("http://127.0.0.1:%d/open?token=%s", d.Port, url.QueryEscape(d.Token)),
		"application/json", bytes.NewReader(body))
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	var answer openAnswer
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("status %d", resp.StatusCode)
	}
	// Something else may listen there by now: only a view of ours is opened.
	if err := json.NewDecoder(resp.Body).Decode(&answer); err != nil || !viewKey.MatchString(answer.Key) {
		return "", errors.New("not a running app")
	}
	for _, p := range answer.Problems {
		fmt.Printf("[app] not opened: %s\n", p)
	}
	q := url.Values{"app": {"1"}, "key": {answer.Key}, "token": {d.Token}}
	return fmt.Sprintf("http://localhost:%d/?%s", d.Port, q.Encode()), nil
}
