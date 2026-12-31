# Changes from upstream

The earlier changes and their commits are recorded in [NANOGRAM.md](NANOGRAM.md).

### LocalAgent confirmations and add-ons

The callback result in `Packages/LocalAgent/Sources/LocalAgent/LocalAgentConcurrency.swift` closes after consumption or timeout. It protects callers from late or repeated replies without holding the lock while waiting. This is suitable for upstream. On sync, run `LocalAgentCallbackResultTests` and check that the action dispatcher still checks permissions after waiting.
