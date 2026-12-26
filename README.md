# Wrist

Read and reply to your [T3 Code](https://t3.codes) agents from Apple Watch, over Wi-Fi or cellular, without your iPhone nearby.

> [!NOTE]
> Wrist is an **unofficial**, open-source companion. It is not affiliated with, endorsed by or maintained by T3 Tools Inc.

<p>
  <img src="docs/images/watch-threads.png" width="180" alt="Thread list on Apple Watch">
  <img src="docs/images/watch-reply.png" width="180" alt="A conversation on Apple Watch">
  <img src="docs/images/watch-question.png" width="180" alt="Answering an agent's question on Apple Watch">
  <img src="docs/images/iphone-home.png" width="180" alt="The iPhone setup app">
</p>

The watch talks directly to your T3 Code server through T3 Connect. There is no VPN to set up, no Wrist server, no extra AI subscription and no Mac to keep running. Your agents, code and keys stay on your T3 Code host.

## What it does

**On Apple Watch**
- Lists your threads across environments, with the ones waiting for you first
- Shows conversations with status, activity, code and tables
- Sends messages by dictation, keyboard, Scribble or a quick reply
- Holds a spoken conversation: talk, wait, hear the answer
- Starts new threads in any project, with any model your server offers
- Answers agents' questions, and stops a running turn
- Keeps drafts and unsent messages through dead spots, and retries without sending twice
- Notifies you and shows waiting threads on your watch face

**On iPhone**
- Connects environments and gives the watch its own sign-in, which you can revoke separately
- Sets up quick replies, voice, notifications and new-thread defaults
- Runs diagnostics

## What you need

- Apple Watch with watchOS 11 or later, and an iPhone with iOS 18 or later for setup
- T3 Code 0.1.16 or later with **T3 Connect** turned on for each environment
- An Apple Account and a computer to sign and install it. Xcode is optional. See [Install](docs/install.md)

## Get started

1. [Install Wrist](docs/install.md) on your iPhone and watch.
2. Open [app.t3.codes](https://app.t3.codes) or the T3 Code desktop app, sign in to T3 Connect and go to **Settings → Environments**. Open your environment's menu and choose **Copy MCP URL**.
3. Open Wrist on your iPhone, paste the address and approve access.
4. Tap **Authorize Apple Watch** and choose **Full access** if you want to message every thread.
5. Open Wrist on your watch.

[Connect your environments](docs/setup.md) explains access levels, several environments and revoking.

## Know before you install

- **Approvals can't be answered from the watch.** T3 Code doesn't let outside apps allow or deny a command, so Wrist shows the request and you answer it in T3 Code. Questions can be answered.
- **Alerts can be late.** watchOS decides when an app may check for news. T3 Code's own app is the one to use for instant alerts.
- **Sign-ins last 30 days.** Renewing takes two taps on your iPhone.

[Limitations](docs/limitations.md) has the full list and the reasons.

## Status

Tested against real T3 Code servers and in simulators. It has **not yet been tested on a physical Apple Watch**, so cellular, dictation and background alerts are unproven on hardware. [Testing](docs/testing.md) says exactly what has been checked and has a list to run on your own watch.

## For developers

- [Architecture](docs/architecture.md)
- [Testing](docs/testing.md)
- [AGENTS.md](AGENTS.md), for coding agents

## License

[MIT](LICENSE). Wrist reuses colours and protocol definitions from T3 Code, which is MIT licensed too. See [third-party notices](THIRD-PARTY-NOTICES.md). "T3 Code" is a name of T3 Tools Inc. and is used here only to say what Wrist works with.
