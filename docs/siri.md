# Siri: how to

How to send a character off on a task with Siri, follow it up, talk to a character out loud, and do the same from Shortcuts, Spotlight and the Action button, step by step. Back to the [README](../README.md); [Siri, Shortcuts and Spotlight](using-the-app.md#siri-shortcuts-and-spotlight) in Using the app has the details.

Siri hears "a\*life" as "a life", so say "in a life" at the end of each phrase.

## Before you start

1. **An iPhone or iPad on iOS 26, or a Mac on macOS 26.** The app needs these now.
2. **Build and install the app** from the latest `main`. Siri learns the phrases from the app as it is installed.
3. **Open the app once and connect it to your server.** Siri goes through the server like the app does, with the address and the device token the app has saved, so set the server up in the app first.
4. **Give the device its token**, which the server needs from every device:
   1. On the server, run `add-device <name>` for it, such as `add-device iphone` (in Docker: `docker compose run --rm a-life add-device iphone`). It prints the token once.
   2. In the app, paste it into **Settings**, under Device token. It is kept in the device's keychain, for that server only, and Siri takes it from there.

   [Device tokens](../a-life-server/README.md#device-tokens) in the server's README has more.
5. **Tailscale has to be on**, as it does for the app. If it isn't, Siri says "Couldn't reach your a\*life server. Is Tailscale on?"
6. **The device has to be unlocked.** A locked iPhone asks you to unlock it first, and a HomePod can't do it at all.

You don't need Apple Intelligence. Where it is on, the device's own model writes the short summary of each task; without it, the summary is the task's first words.

## Send a character on a task

Say one of these:

- "Send an agent on a task in a life"
- "Give the Builder a task in a life"
- "Ask the Builder in a life"

If you don't say who, Siri asks "Who should do it?", and then what they should do. The task goes as soon as you've said it, with no "are you sure": saying who and what already is that. Siri shows who you sent, in their shirt colour, with the task in at most eight words and a button that opens their conversation.

In the conversation, the task shows as from "You, through Siri", and the character is told that Siri may have misheard you.

Name a character with "the" or without, and with "agent" after the name or without: "Ask Builder", "Ask the Builder", "Ask Builder agent" and "Ask the Builder agent" all work, and the same goes for every phrase that names a character.

Any character on the lot works, including one the Team Lead added a moment ago: the app tells Siri the characters' names whenever who is on the lot changes.

A character that is waiting for you to answer a request takes no task until you have, and Siri says so.

## Follow it up

- **"How's the Builder getting on in a life?"** or **"Check on my task in a life"** says how the task is going: still working (with what it is doing, its helpers and how many steps it has taken), waiting for you to answer a request (and for which tool), paused until the usage limit resets, stopped, finished or failed. For one that has finished, Siri reads the first sentences of the reply. It checks your latest task with the character you name, or else your latest at all, and only tasks you sent from this device. The card has **Open**, and **Stop** while the task is still going.
- **"Who's on the lot in a life?"** lists the characters, what each is for and what each is doing.
- **"Stop the Builder in a life"** stops whatever that character is doing, not only your task, so Siri asks first.

You can't allow or deny a character's requests with Siri. Do that in the app, where you can read what the character wants to run, or out loud while you talk to the character (below).

## Talk to a character out loud

Say one of these:

- "Talk to the Builder in a life" (or "Talk to Builder", "Talk to the Builder agent")
- "Talk to an agent in a life" or "Talk to my agents in a life", to talk hands-free

a\*life opens, in Minimal (if the lot was showing, it switches to Minimal, and opens there from then on until you switch back), picks the character in the list once the server has listed it, and starts talking: what you say is sent to it once you pause, and its replies are said back in its voice. Hands-free, it asks "Who would you like to talk to?" first. Say "goodbye" when you're done. [Talking to a character](using-the-app.md#talking-to-a-character) has everything you can say, and how requests are asked.

- It opens the app, rather than talking through Siri, so the device has to be unlocked.
- The first time, a\*life asks for the microphone.
- If the server doesn't list the character within ten seconds, the app opens without talking.

## Shortcuts, Spotlight and the Action button

The same actions are in the Shortcuts app, under a\*life:

- **Send an Agent on a Task** returns the task, so a shortcut can carry on with it. It also takes files, up to 15 MB each.
- **Wait for a Task** follows a task until it finishes, or for two minutes at most, and returns the reply as text, to hand on to the Use Model action, say.
- **Check on a Task**, **Who's on the Lot**, **Talk to an Agent** and **Stop an Agent**, as above.
- **Open an Agent** opens a character's conversation.
- **Find Agents** lists who is on the lot.

On a Mac, press ⌘-Space, type "send agent", press Tab, pick the character, press Tab again and type the task.

On an iPhone with an Action button, open Settings, then **Action Button**, swipe to **Shortcut**, choose a shortcut and pick **Send an Agent** under a\*life. Pressing the button then asks who and what, as Siri does. Pick **Talk to an Agent** instead, and the button opens a\*life talking hands-free.

## If it doesn't work

- **Siri doesn't know the phrase**: open the app once after you install it, and check that you said "in a life". Siri learns new phrases only when the app is installed, so after an update that adds some, install it again and open it once.
- **"Couldn't reach your a\*life server. Is Tailscale on?"**: turn Tailscale on, check that the server is running, and check the address in the app's Settings.
- **"Your a\*life server needs this device's token"**: the token in the app's Settings is missing, or the server doesn't know it (it was taken away with `remove-device`, or is the old `ALIFE_TOKEN`). Run `add-device` on the server and paste the new one in.
- **"You haven't sent … on a task from this device lately"**: Check on a Task only knows the tasks sent from the device you ask on.
- **"… isn't on the lot any more"**: the character has left the lot since you saved the shortcut.

Coming later: the Lock Screen, Handoff, the share sheet and more of Spotlight. See [the plan](plans/siri-agent-tasks.md).
