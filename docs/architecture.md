# Architecture

```
Apple Watch ──────── HTTPS ───────┐
   ▲                              ▼
   │ sign-in, settings     T3 Connect tunnel ──▶ T3 Code server ──▶ agents
   │ (WatchConnectivity)          ▲                   │
iPhone ───────────── HTTPS ───────┘                   └──▶ linked environments
```

Both apps speak to T3 Code's MCP endpoint (`https://<environment>/mcp`) with their own token. The iPhone is needed for setup and nothing after it. There is no Wrist backend.

## Code

| Folder | Contents |
| --- | --- |
| `apps/watchos` | The watch app |
| `apps/widgets` | The complication |
| `apps/ios` | The setup app |
| `packages/T3Models` | Wire types and domain types |
| `packages/T3Authentication` | OAuth and the loopback redirect |
| `packages/T3Client` | MCP over HTTP, and the T3 Code tools |
| `packages/SharedStorage` | Keychain, cache, preferences, iPhone–watch messages |
| `packages/WristCore` | State and behaviour without UI: inbox, conversations, outbox, alerts, voice |
| `packages/DesignSystem` | Colours, status dots, Markdown |
| `packages/wrist-probe` | A command-line check against a real server |

Views hold no networking. They read `@Observable` stores from WristCore, which call the `T3Service` protocol. Everything except the views builds and tests on Linux.

`apps/Wrist.xcodeproj` is generated from `apps/project.yml` and committed, so building needs only Xcode.

## Sign-in

T3 Code is its own OAuth 2.1 server: dynamic registration, PKCE, no client secret.

1. The iPhone reads the server's metadata and stops if any endpoint is on another host.
2. It registers itself and opens T3 Code's approval page in the system sign-in sheet.
3. T3 Code redirects to `http://127.0.0.1:<port>/callback`. It refuses custom URL schemes, so the app listens on loopback for that one request, then closes the sheet.
4. It checks `state` and `iss` and trades the code for a token.

The watch's sign-in runs the same way on the iPhone, as a separate client. Its token is sent over WatchConnectivity, which Apple encrypts. The iPhone keeps a copy for one purpose: T3 Code revokes a token by its value, and a lost watch can't do that itself.

Tokens are stored in the Keychain as "after first unlock, this device only": background checks can read them, and backups don't contain them.

## Talking to T3 Code

Wrist uses the sessionless MCP protocol (`2026-07-28`), where every request stands alone. A watch that slept or changed networks has nothing to rebuild. It falls back to `2025-06-18` sessions on servers without it.

Wrist decodes leniently: unknown statuses and missing fields don't break a screen. A tool that a server doesn't have turns into "Update T3 Code", not a crash.

## Sending exactly once

A watch often loses its connection after the server got the message but before the reply arrives. So:

1. The message and a request ID are saved before anything is sent.
2. A lost reply is retried with the **same** ID. T3 Code answers a repeated ID with the first result.
3. A refusal is never retried.
4. If the outcome is unknown and the ID may no longer count, after a new sign-in or ten minutes, Wrist asks before sending again.

Answers to questions have no request ID in T3 Code. Wrist checks whether the question is still open before it retries.

## Staying current

An open conversation is polled every few seconds while the agent works, and less often as nothing changes. The list is polled once a minute, or every 20 seconds while something runs. Nothing is polled while the app is closed: watchOS grants background checks, which read T3 Code's event feed.

What is on screen comes from a cache first and says so until fresh data arrives.

## Security

- `https` only, except loopback for development. Redirects are refused, so a token can't be sent to another host.
- Agent output is untrusted. It is shown as text, links in it can't be opened on the watch, and nothing in it is run.
- Tokens, addresses and messages are never logged. The diagnostics report removes hosts and tokens.
- No analytics, and no third-party code in the apps.
- Cached messages are protected by the system until the device is first unlocked. Signing out deletes them.

## Design

Colours come from T3 Code's mobile app. `scripts/check-tokens.py <t3code checkout>` reports when upstream changes one. Type, navigation, controls and symbols are the system's.
