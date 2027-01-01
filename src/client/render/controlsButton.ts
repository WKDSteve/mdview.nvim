// src/client/render/controlsButton.ts
//
// "Show all controls": the button that puts the frame (frame/) around the plain
// preview. It stands at the end of the group bar; without that bar, at the
// lower edge next to "Copy" and "Rendered | Source".

export interface ControlsButton {
  /** Put it where it belongs: after the group bar was drawn again, came or went. */
  place(): void;
  setHidden(hidden: boolean): void;
  focus(): void;
}

export function installControlsButton(
  onClick: () => void,
  doc: Document = document,
): ControlsButton {
  const button = doc.createElement('button');
  button.type = 'button';
  button.className = 'mdview-controls-button';
  button.textContent = 'Show all controls';
  button.title = 'Side bars, outline, options and all commands around the document';
  button.addEventListener('click', onClick);
  let focused = false;
  button.addEventListener('focus', () => (focused = true));
  button.addEventListener('blur', () => {
    // Taken out with the bar it stands in, it loses the focus without a choice.
    if (button.isConnected) focused = false;
  });

  const place = (): void => {
    const parent = doc.getElementById('mdview-groupbar') ?? doc.body;
    if (button.parentElement === parent) return;
    const again = focused;
    parent.append(button);
    if (again && !button.hidden) button.focus({ preventScroll: true });
  };
  place();
  return {
    place,
    setHidden: hidden => (button.hidden = hidden),
    focus: () => button.focus({ preventScroll: true }),
  };
}
