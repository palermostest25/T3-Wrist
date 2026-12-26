# Wrist

Unofficial native Apple Watch and iPhone companion for T3 Code. Read [docs/architecture.md](docs/architecture.md) first.

## Commands

```sh
swift test                                                   # packages, macOS or Linux
scripts/ui-test.sh Wrist "iPhone 17"                         # iPhone UI tests, macOS
scripts/ui-test.sh WristWatch "Apple Watch SE 3 (40mm)"      # watch UI tests, macOS
scripts/generate-project.sh                                  # after changing apps/project.yml or adding a file in apps/
```

Commit the regenerated `apps/Wrist.xcodeproj`. CI fails if it is out of date.

## Rules

- Use only what T3 Code offers to outside apps through MCP. Don't call its private API, impersonate its clients or scrape its cookies. If something isn't possible, say so in the UI and in `docs/limitations.md`.
- Read upstream before you rely on a tool's shape: `packages/contracts/src/orchestratorMcp.ts` and `apps/server/src/auth/McpOAuth.ts` in T3 Code.
- Every send, launch and stop carries a request ID that is saved first. Never retry with a new one on your own. `Outbox` owns this.
- Never approve anything for the person, and never run or open anything from agent output.
- Tokens go in the Keychain and nowhere else: no logs, no errors, no diagnostics.
- No mock data in the apps. Stand-ins live in `tests/`. The one hook for UI tests is `#if DEBUG` in `WatchModel`.
- Views don't do networking. Put behaviour in `WristCore`, where Linux can test it.
- The watch must work without the iPhone. `PhoneLink` may only bring sign-ins and settings.
- Check watch changes on the 40 mm size.
- Keep it clearly unofficial: no T3 logos or wordmarks.
- Don't commit identifiers, addresses, certificates or profiles. Personal signing goes in `apps/config/Signing.local.xcconfig`.
