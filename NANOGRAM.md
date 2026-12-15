# Nanogram changes to Dictator

Fork branch `nanogram`, based on TelegramMessenger/Dictator `a14fb34d` (pinned as `tools/agent-harness` in Telegram macOS 13.5).

1. `63d199d` Lock more screens from the agent (`settings.developer`, `settings.nanogramfeatures`, `settings.lockdown`, `alerts.lockdown`, `sessions.`, `passport.`) and read the asset public key from `TGDictatorAssetPublicKey` instead of the Sparkle `SUPublicEDKey` (Nanogram has its own Sparkle key).
2. `1eae377` LocalAgentSocketWatcher: stop retrying when access is denied. Nanogram is not signed by Telegram's team, so opening the official app-group container fails with EPERM. The watcher retried every 5 s forever (about 189 stat/open calls in 70 s from three watchers, and possible "access data from other apps" prompts). Now EPERM/EACCES from open, or EPERM from stat, is a terminal `denied` state: one log line, no more filesystem work until `start()` is called again. Missing directories keep the 5 s retry. Open/stat and the retry delay are injectable for tests.
