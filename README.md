# Agent Inbox for macOS

Get a native notification when an agent needs a decision. Click it to open the right thread in [Plannotator Inbox](https://github.com/backnotprop/plannotator), or press **⌘0** to see everything waiting for you across linked machines.

![The native queue shows a blocked agent on Alpha and a plan awaiting review on Beta.](docs/screenshots/queue.png)

**⌘1** opens the full Inbox. Search, review plans and reply in the same Plannotator interface you use in a browser.

![The Plannotator thread on Alpha asks whether to keep the original booking price and offers two choices.](docs/screenshots/thread.png)

*Both screenshots use sample conversations. The queue and thread show the same booking decision.*

## Get started

You need macOS 14 or later, Xcode with Swift 6, and a local Plannotator Inbox. The app builds from source with no third-party Swift dependencies.

1. Run `plannotator inbox status`. If you haven't started Inbox yet, run `plannotator inbox` first. Agent Inbox expects the default data directory (`~/.plannotator`).
2. Clone the repository, build and open the app:

   ```sh
   git clone https://github.com/0011001011/agent-inbox-mac.git
   cd agent-inbox-mac
   scripts/install
   open "$HOME/Applications/Agent Inbox.app"
   ```

3. Click **Enable notifications** and allow notifications in macOS. Press **⌘,** to send a test notification, hide previews, mute individual machines or enable launch at login.

A local Inbox is enough. To add another machine, link it in Plannotator and check `plannotator inbox link --list`. Agent Inbox discovers the names and connections from the local service. No app configuration or rebuild is required.

## Everyday use

| Shortcut | What happens |
| --- | --- |
| **⌘0** | Open **Needs attention**, the native queue. Counts represent threads, not individual questions. |
| **⌘1** | Return to the full Inbox. Use the sidebar to filter by machine. |
| **⌘W** | Close the window and keep receiving alerts. |
| **⌘Q** | Quit Agent Inbox and stop native alerts. Plannotator keeps running. |

The first complete list from each machine is silent. After that, alerts are grouped by machine and thread. Decisions request a sound; ordinary updates are silent. A thread already visible in the foreground won't trigger an alert. macOS Focus and notification settings still apply. Live alerts require an awake computer and a reachable Inbox.

## What happens when Plannotator updates?

**A compatible Plannotator update does not require rebuilding Agent Inbox.** The app displays the web interface served by your local Inbox in WebKit. It doesn't bundle a copy of that interface. An **Update** button inside Inbox refers to Plannotator, not the macOS app.

1. **Update Plannotator** using the method that manages your installation. If your installation pins a version, update that pin through its usual process. Replacing the CLI alone doesn't change an already running service.
2. **Restart the local Inbox service** if the updater hasn't already done so. Check `plannotator inbox status`. Agent Inbox retries automatically, reads the current port and session, and verifies the service before reconnecting. A new session loads the new web interface and the app tries to reopen the current thread.
3. **Check the native queue and alerts.** These are Swift features, not part of the web page. A new web feature can appear in **⌘1** without changing **⌘0**. Changes to Plannotator's thread format, event stream or deep links may require a corresponding Agent Inbox release.

If something breaks, open the local address reported by `plannotator inbox status` in a browser. If that also fails, check the service first. If the browser works but the queue or notification links don't, check compatibility with the steps below.

To update **Agent Inbox itself**, quit with **⌘Q**, get the updated source and rerun `scripts/install`. The installer refuses to overwrite a running app. Builds are ad hoc signed by default and aren't notarized. Set `SIGN_IDENTITY` to use your own signing identity. Recheck notification permission after rebuilding.

## Compatibility and development

Tested with **Plannotator 0.29.55**. To check a candidate version before upgrading your running service, put its `plannotator` executable first on `PATH` and run from a graphical macOS session:

```sh
plannotator --version
swift test
scripts/smoke
```

The smoke test starts three disposable local Inboxes, links two of them and simulates notification clicks with the window closed. It checks thread navigation, a disconnected peer and a local service restart without duplicate alerts. It doesn't use your real Inbox or request notification permission. It tests one version at a time, not an in-place data migration.

Use `scripts/bundle release` to build without installing. To regenerate screenshots, run `KEEP_LAB=1 scripts/smoke` and look for `dashboard.png` and `web.tiff` in the printed lab directory. Keep only the images and delete the lab afterwards: it contains temporary service credentials.

The native client verifies the local server session, listens to `/api/inbox/events` and refreshes `/api/inbox/threads` with `machines=1`. WebKit uses a nonpersistent profile. Web notifications are disabled in this window only. The app records IDs, timestamps and priority levels for deduplication, not notification text.

To remove the app, disable launch at login, quit and move it to the Trash. Plannotator retains your conversations and machine links.

## License

[MIT](LICENSE) © 2026 0011001011.
