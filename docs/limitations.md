# Limitations

Wrist only uses what T3 Code offers to outside apps: its MCP server. Most limits below follow from that. Checked against T3 Code 0.1.18.

## Set by T3 Code

- **Approvals can't be answered.** `t3_pending_request` answers questions and refuses approvals. Wrist shows what is waiting and sends you to T3 Code.
- **No list of your environments.** An app is approved by one server at a time. Linked environments are the exception.
- **30-day sign-ins.** There is no refresh token, so you renew by approving again.
- **Messages are marked as coming from an app.** T3 Code records messages sent through MCP as created by an agent. They are in the same thread for you and the agent, but the official apps may label them differently.
- **The access level is a ceiling.** Wrist can't message a thread that runs with more access than its sign-in has.
- **Alerts only come from the server you signed in to**, not from environments it is linked to. The thread list does include those.
- **No message previews in the thread list.** Wrist loads them for your most recent threads, so older rows only show a status.
- **A question has to be answered first.** T3 Code refuses messages to a thread while its agent waits on a question.
- **No attachments.** The watch sends text.
- **T3 Code's voice transcription isn't available to outside apps**, so voice uses Apple's.

## Set by watchOS

- **Alerts can be late.** Apps get a few background checks an hour at best, and more with a complication on the current watch face. Instant alerts need a push from Apple's servers, which only the app's developer can send. See below.
- **No hands-free listening.** watchOS has no speech recognition for apps, so voice mode opens system dictation for each turn, and you finish it with a tap.
- **Voice stops when the app closes.** Wrist doesn't claim background audio it isn't entitled to.
- **Watch apps are always dark.** The theme setting applies to the iPhone.

## Instant alerts, if you want to build them

T3 Code can send its thread events to a webhook. A small service of your own could turn these into push notifications with an APNs key from a paid Apple Developer account. Wrist doesn't include one: it would need your push key and a server that can see when your threads change, and nothing else in Wrist needs either.
