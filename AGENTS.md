# Agent instructions

## Git

- Do not commit unless the user explicitly asks. Leave changes unstaged or staged for the
  user to review; never create a commit on your own initiative.

## Simulators and devices

- Before starting any simulator interaction session, check what is already booted:
  `xcrun simctl list devices | grep -i booted`.
- Reuse the simulator that is already open. Do not boot, create, or switch to a
  different simulator while one is active.
- If more than one simulator is booted, do not guess: ask which one to use.
- Never launch a new simulator as part of verification. Attach to the existing
  booted device and install/run the app there.
- If you accidentally start an extra simulator, shut it down before continuing.
- Leave the simulator and app state as close to how you found it as possible.

## Verification

- Prefer the already-running simulator for all UI checks and screenshots.
- Report which simulator UUID was used when reporting verification results.
