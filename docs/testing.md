# Testing

## Automated

| What | How |
| --- | --- |
| Packages: decoding, sign-in, MCP, outbox, inbox, voice, alerts | `swift test`, on macOS or Linux |
| iPhone app in a simulator | `scripts/ui-test.sh Wrist "iPhone 17"` |
| Watch app in a simulator | `scripts/ui-test.sh WristWatch "Apple Watch SE 3 (40mm)"` |
| Sign-in from iPhone to a paired watch simulator | `scripts/handoff-test.sh` |

The UI tests run against `tests/stub_server.py`, a stand-in for T3 Code that the apps reach over real HTTP. The iPhone test goes through the real system sign-in sheet and loopback redirect. Screenshots are attached to every [CI run](https://github.com/palermostest25/T3-Wrist/actions).

## Against a real server

`wrist-probe` runs the apps' own sign-in, networking, inbox, outbox and conversation code from a terminal:

```sh
swift run wrist-probe https://<environment>/mcp
swift run wrist-probe https://<environment>/mcp --send <threadId> "What's the status?"
swift run wrist-probe https://<environment>/mcp --launch <projectId> "Ask me a question" --answer
```

It prints what happened and revokes its access when it ends. `--send` and `--launch` run a real agent.

Checked this way on 26 December 2026:

| | T3 Code 0.1.16, through T3 Connect | T3 Code 0.1.18, on loopback |
| --- | --- | --- |
| Sign in, read threads and projects | Passed | Passed |
| Message an existing thread and get the agent's reply | Passed | Not run |
| Start a thread | Passed | Passed, in a linked environment |
| Answer an agent's question | Passed | Not run |
| Completion and question events | Passed | Not run |
| Refusal when the access level is too low | Passed | Not run |
| Revoke, then get refused | Passed | Passed |

The 0.1.18 server had no agent signed in, so its turn failed. Wrist showed that correctly.

## Not yet checked

These need hardware or a person, and are **unproven**:

- [ ] Install on a physical iPhone and Apple Watch
- [ ] Approve through T3 Connect's hosted page in the sign-in sheet
- [ ] Turn off the iPhone, then read and reply over cellular
- [ ] The same over Wi-Fi
- [ ] Dictate a message, and hold a voice conversation through the speaker and through AirPods
- [ ] Lose the connection while sending, and see the message arrive once
- [ ] Get a notification while the app is closed, reply from it, and time how late it was
- [ ] Complication on a watch face
- [ ] Revoke the watch from the iPhone while the watch is away
- [ ] VoiceOver and the largest text size
- [ ] A day of battery use

**The full test:** leave your iPhone and Mac behind. On a cellular watch, open a thread that runs on your server, dictate a message, send it and read the reply. Then check that the exchange is in T3 Code.
