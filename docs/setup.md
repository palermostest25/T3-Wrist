# Connect your environments

## Turn on T3 Connect

The watch reaches your server through T3 Connect, so turn it on for every environment you want on your wrist: in T3 Code, open **Settings → Sharing & access**. On a server without a screen, `t3 up --connect` does the same. It gives your server a public `https://` address that only approved apps can use, so you need no VPN and no open ports, on the server or on the watch.

Any other `https://` address that reaches the server works too. Plain `http://` addresses are refused.

## Connect the iPhone

1. Open T3 Code on your computer or at [app.t3.codes](https://app.t3.codes). T3 Code's phone app doesn't show this address. Go to **Settings → Environments**, open your environment's menu and choose **Copy MCP URL**.
2. In Wrist, tap **Connect to T3 Code** and paste it.
3. T3 Code's approval page opens. **Read only** is enough for the iPhone.

If your server is too old for one-tap approval, the page asks for a pairing code instead. Create one in T3 Code under **Settings → Sharing & access**.

## Authorize the watch

The watch gets its own sign-in, so losing it or revoking it doesn't affect your iPhone. The level you pick decides what it can do:

| Access | Read threads | Message supervised threads | Message full-access threads |
| --- | --- | --- | --- |
| Read only | Yes | No | No |
| Supervised | Yes | Yes | No |
| Full access | Yes | Yes | Yes |

T3 Code has two levels in between, **Auto-accept edits** and **Auto**, which work the same way: the watch can message threads up to the level you choose. A new thread uses your T3 Code default, capped at that level.

Choose the lowest level that covers the threads you use. Someone holding your unlocked watch can do whatever it can, so keep a passcode on it.

The sign-in travels to the watch over Apple's encrypted link between your devices. Keep the watch near until the iPhone says it is authorized, then you can leave the iPhone behind.

## More environments

T3 Code has no way for an app to list the environments on your account, so connect each one with its own MCP URL.

There is a shortcut. Environments you linked in T3 Code (`t3 environment link`) appear by themselves, because your server passes requests on to them.

## Renew, revoke, sign out

- Sign-ins last 30 days, set by T3 Code. Open the environment in Wrist and tap **Sign in again** and, for the watch, **Authorize again**.
- **Revoke watch access** ends the watch's sign-in on the server at once, wherever the watch is.
- **Sign out and remove** ends both.
- T3 Code lists both under **Settings → Sharing & access** as "Wrist on iPhone" and "Wrist on Apple Watch". You can revoke them there too.
