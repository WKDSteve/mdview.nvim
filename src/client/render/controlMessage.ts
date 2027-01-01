// src/client/render/controlMessage.ts
//
// The \x02 control message from Neovim (:MDViewCursor, :MDViewZoom, :MDView
// edit, a notice, ...): JSON with optional fields. parseControl keeps only the
// fields that have the right type, so applying them needs no further checks.

import {
  parseBuffers,
  parseGroups,
  parseTabs,
  type BufEntry,
  type GroupEntry,
  type TabEntry,
} from './tabBar';
import {
  parseFiles,
  parseOpenFiles,
  parsePlaces,
  type FileList,
  type FilePlaces,
  type OpenFiles,
} from './filePicker';
import { parseApp, parseBrowse, type AppState, type Browse } from './appState';
import { parseSettings, type Settings } from './settings';
import { toastKind, type ToastKind } from './toast';

export interface ControlMessage {
  overlay?: { name: string; on: boolean };
  overlays?: Record<string, boolean>;
  overlayData?: { name: string; data: unknown };
  reveal?: boolean;
  cursor?: string;
  /** Block-marker blink: `true`/a number of ms to blink, `false` for steady (see parseCursorBlink). */
  cursorBlink?: boolean | number;
  cursorParagraph?: boolean;
  /** True when the key is present at all: `false` drops back to the theme's tint. */
  hasCursorParagraphBg: boolean;
  cursorParagraphBg?: unknown;
  zoom?: number;
  /** True when the key is present at all: `false` removes the badge. */
  hasDisplayLang: boolean;
  displayLang?: unknown;
  blankLines?: boolean;
  sourceView?: boolean | 'toggle';
  images?: string;
  /** Non-empty, cut to MAX_NOTICE_LENGTH. */
  notice?: string;
  /** The color of the notice: a known kind, else an error. */
  noticeKind?: ToastKind;
  /** A button of the notice (a fixed id; the label is text, cut to a few characters). */
  noticeAction?: { id: NoticeActionId; label: string };
  editBlocks?: boolean;
  clickCursor?: boolean;
  selectionSync?: boolean;
  /** True when the key is present at all: `false` clears the highlight. */
  hasSelection: boolean;
  selection?: unknown;
  /** The bar of Neovim tabs: the tabs to show, or `false` to remove it. */
  tabs?: TabEntry[] | false;
  /** The bar of Neovim buffers: the buffers to show, or `false` to remove it. */
  buffers?: BufEntry[] | false;
  /** The bar of Neovim tabs with their buffers, or `false` to remove it. */
  groups?: GroupEntry[] | false;
  /** The case icon of the group bar: browser.case_dir as a label, or `false` for none. */
  caseDir?: string | false;
  /** The files of Neovim's cwd, the answer to "Open…" (render/filePicker). */
  files?: FileList;
  /** Which files of that list are open as buffers now (render/filePicker). */
  openFiles?: OpenFiles;
  /** Which folders its two buttons stand for now (render/filePicker). */
  filePlaces?: FilePlaces;
  /** A theme as `?theme=` names it (themes/theme.ts). */
  theme?: string;
  highlighter?: string;
  externalLinks?: string;
  linkClick?: string;
  syncCheckboxes?: boolean;
  syncFields?: boolean;
  /** The controls around the document (frame/). */
  controls?: boolean;
  /** What the page may switch in Neovim (render/settings). */
  settings?: Settings;
  /** The local app: start page, open folders, recent files (render/appState). */
  app?: AppState;
  /** The local app: one folder in its dialog. */
  browse?: Browse;
}

export const MAX_NOTICE_LENGTH = 200;
export const MAX_ACTION_LABEL = 40;
/** The buttons a notice may carry; the page never makes one up. */
export const NOTICE_ACTIONS = ['normal'] as const;
export type NoticeActionId = (typeof NOTICE_ACTIONS)[number];

function parseNoticeAction(raw: unknown): { id: NoticeActionId; label: string } | undefined {
  if (!isObject(raw)) return undefined;
  const id = NOTICE_ACTIONS.find(known => known === raw.id);
  if (id === undefined || typeof raw.label !== 'string' || raw.label === '') return undefined;
  return { id, label: raw.label.slice(0, MAX_ACTION_LABEL) };
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null;
}

/** At most this many characters of the case folder's label. */
const MAX_CASE_DIR = 1000;

/** The control message in `json`, or null when it is not a JSON object. */
export function parseControl(json: string): ControlMessage | null {
  let raw: unknown;
  try {
    raw = JSON.parse(json);
  } catch {
    return null;
  }
  if (!isObject(raw) || Array.isArray(raw)) return null;

  const msg: ControlMessage = {
    hasDisplayLang: 'displayLang' in raw,
    hasSelection: 'selection' in raw,
    hasCursorParagraphBg: 'cursorParagraphBg' in raw,
  };
  if (isObject(raw.overlay)) {
    const { name, on } = raw.overlay;
    if (typeof name === 'string' && typeof on === 'boolean') msg.overlay = { name, on };
  }
  if (isObject(raw.overlays)) msg.overlays = raw.overlays as Record<string, boolean>;
  if (isObject(raw.overlayData)) {
    const { name, data } = raw.overlayData;
    if (typeof name === 'string') msg.overlayData = { name, data };
  }
  if (typeof raw.reveal === 'boolean') msg.reveal = raw.reveal;
  if (typeof raw.cursor === 'string') msg.cursor = raw.cursor;
  if (typeof raw.cursorBlink === 'boolean' || typeof raw.cursorBlink === 'number') {
    msg.cursorBlink = raw.cursorBlink;
  }
  if (typeof raw.cursorParagraph === 'boolean') msg.cursorParagraph = raw.cursorParagraph;
  if (msg.hasCursorParagraphBg) msg.cursorParagraphBg = raw.cursorParagraphBg;
  if (typeof raw.zoom === 'number') msg.zoom = raw.zoom;
  if (msg.hasDisplayLang) msg.displayLang = raw.displayLang;
  if (typeof raw.blankLines === 'boolean') msg.blankLines = raw.blankLines;
  if (typeof raw.images === 'string') msg.images = raw.images;
  if (typeof raw.sourceView === 'boolean' || raw.sourceView === 'toggle') {
    msg.sourceView = raw.sourceView;
  }
  if (typeof raw.notice === 'string' && raw.notice !== '') {
    msg.notice = raw.notice.slice(0, MAX_NOTICE_LENGTH);
    msg.noticeKind = toastKind(raw.noticeKind);
    const action = parseNoticeAction(raw.noticeAction);
    if (action) msg.noticeAction = action;
  }
  if (typeof raw.editBlocks === 'boolean') msg.editBlocks = raw.editBlocks;
  if (typeof raw.clickCursor === 'boolean') msg.clickCursor = raw.clickCursor;
  if (typeof raw.selectionSync === 'boolean') msg.selectionSync = raw.selectionSync;
  if (msg.hasSelection) msg.selection = raw.selection;
  const tabs = parseTabs(raw.tabs);
  if (tabs !== undefined) msg.tabs = tabs;
  const buffers = parseBuffers(raw.buffers);
  if (buffers !== undefined) msg.buffers = buffers;
  const groups = parseGroups(raw.groups);
  if (groups !== undefined) msg.groups = groups;
  if (raw.caseDir === false) msg.caseDir = false;
  else if (typeof raw.caseDir === 'string' && raw.caseDir !== '') {
    msg.caseDir = raw.caseDir.slice(0, MAX_CASE_DIR);
  }
  const files = parseFiles(raw.files);
  if (files !== undefined) msg.files = files;
  const openFiles = parseOpenFiles(raw.openFiles);
  if (openFiles !== undefined) msg.openFiles = openFiles;
  const filePlaces = parsePlaces(raw.filePlaces);
  if (filePlaces !== undefined) msg.filePlaces = filePlaces;
  if (typeof raw.theme === 'string' && raw.theme !== '') msg.theme = raw.theme;
  if (typeof raw.highlighter === 'string') msg.highlighter = raw.highlighter;
  if (typeof raw.externalLinks === 'string') msg.externalLinks = raw.externalLinks;
  if (typeof raw.linkClick === 'string') msg.linkClick = raw.linkClick;
  if (typeof raw.syncCheckboxes === 'boolean') msg.syncCheckboxes = raw.syncCheckboxes;
  if (typeof raw.syncFields === 'boolean') msg.syncFields = raw.syncFields;
  if (typeof raw.controls === 'boolean') msg.controls = raw.controls;
  const settings = parseSettings(raw.settings);
  if (settings !== undefined) msg.settings = settings;
  const app = parseApp(raw.app);
  if (app !== undefined) msg.app = app;
  const browse = parseBrowse(raw.browse);
  if (browse !== undefined) msg.browse = browse;
  return msg;
}
