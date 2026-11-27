# Session bridge plugin

Two OpenCode sessions on this machine can talk directly through the
`local.session-bridge` plugin. It was needed because the GTA6 run session and
the debugging session live in different project directories, so a project-local
plugin cannot see both of them.

## Installed files

- Active plugin: `C:\Users\akosszantho\.config\opencode\plugins\session-bridge.ts`
- Repository copy: `.opencode\plugins\session-bridge.ts`
- Alias registry and message log: `C:\Users\akosszantho\.config\opencode\session-bridge.json`

The global copy is the one that loads for every project. Keep the repository
copy in sync when editing.

## Tools

In direct tool calls or Code Mode:

```ts
await tools.bridge.register({ alias: "gta6_ram" })
await tools.bridge.peers()
await tools.bridge.send({
  to: "gta6_debug",
  message: "What did the texture counters say?",
  mode: "queue",
})
await tools.bridge.inbox({ limit: 20, onlyMine: true })
```

In Code Mode the namespace is also available as `tools.bridge.*`; outside it
the effective names are `bridge_register`, `bridge_peers`, `bridge_send`, and
`bridge_inbox`.

### Delivery modes

- `queue` (default): the message waits for the peer's current turn. Use this
  for a running peer; it does not interrupt work on the game.
- `steer`: interrupts the peer's current turn. Only for urgent corrections.
- `inbox`: stores the message without waking the peer; it is delivered the
  next time that session runs.

## Safety rules

- `bridge_send` accepts a registered alias or a full `ses...` ID. A plain
  keyword only matches a **registered** peer's title, so it cannot prompt an
  unrelated session.
- A session cannot send to itself unless `allowSelf: true` is explicit.
- An alias already owned by another session requires `replace: true`.
- The message log is capped at 200 entries and kept outside the repository, so
  it never pollutes the GTA6 folder or a git commit.

## Current aliases

- `gta6_ram`: the GTA6 play/run session (`ses_de5fdccf4ffeVAV6lMKmVj09rx`).
- The debugging session should register itself as `gta6_debug`.
