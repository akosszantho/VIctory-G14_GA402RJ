/**
 * Global OpenCode session bridge.
 *
 * Installed in the user config so sessions in different project locations can
 * talk to each other. Adds a `bridge` tool namespace with an opt-in alias
 * registry and a small JSON log in the OpenCode config directory.
 */
import { Plugin } from "@opencode/plugin"
import { mkdir, readFile, writeFile } from "node:fs/promises"
import { dirname, join } from "node:path"

const NS = "bridge"
const STATE_FILE = join(
  process.env.USERPROFILE || process.env.HOME || "",
  ".config",
  "opencode",
  "session-bridge.json",
)
const MAX_LOG = 200
const ALIAS = /^[A-Za-z0-9_-]{1,32}$/

const result = (value: unknown) => ({ content: JSON.stringify(value, null, 2) })

const obj = (properties: Record<string, unknown>, required: string[] = []) => ({
  type: "object",
  properties,
  required,
  additionalProperties: false,
})
const text = (description: string) => ({ type: "string", description })
const bool = (description: string) => ({ type: "boolean", description })
const integer = (description: string) => ({ type: "integer", description, minimum: 1, maximum: 200 })

type Peer = { sessionID: string; title: string; directory?: string; time: number }
type Entry = {
  seq: number
  time: number
  from: string
  fromID: string
  to: string
  toID: string
  mode: string
  message: string
  inboxID?: string
}
type State = { peers: Record<string, Peer>; log: Entry[] }

async function readState(): Promise<State> {
  try {
    const parsed = JSON.parse(await readFile(STATE_FILE, "utf8"))
    return {
      peers: parsed?.peers && typeof parsed.peers === "object" ? parsed.peers : {},
      log: Array.isArray(parsed?.log) ? parsed.log : [],
    }
  } catch {
    return { peers: {}, log: [] }
  }
}

async function writeState(state: State): Promise<void> {
  await mkdir(dirname(STATE_FILE), { recursive: true })
  await writeFile(STATE_FILE, JSON.stringify(state, null, 2), "utf8")
}

async function listSessions(ctx: any): Promise<any[]> {
  const page = await ctx.session.list({ limit: 100 })
  return Array.isArray(page?.data) ? page.data : []
}

async function selfSession(ctx: any, sessionID: string): Promise<any | undefined> {
  try {
    return await ctx.session.get({ sessionID })
  } catch {
    return (await listSessions(ctx)).find((s) => s.id === sessionID)
  }
}

async function labelFor(ctx: any, state: State, sessionID: string): Promise<string> {
  for (const [alias, peer] of Object.entries(state.peers)) {
    if (peer?.sessionID === sessionID) return alias
  }
  const found = (await listSessions(ctx)).find((s) => s.id === sessionID)
  return found?.title || String(sessionID).slice(-8)
}

async function resolveTarget(ctx: any, state: State, to: unknown, sessionID: string, allowSelf: unknown) {
  const value = String(to ?? "").trim()
  if (!value) throw new Error("bridge_send needs a `to` alias or a full session ID (ses...).")

  const sessions = await listSessions(ctx)
  let found = value.startsWith("ses") ? sessions.find((s) => s.id === value) : undefined

  if (!found && state.peers[value.toLowerCase()]) {
    const alias = value.toLowerCase()
    found = sessions.find((s) => s.id === state.peers[alias].sessionID)
  }

  if (!found) {
    // Title matching is limited to registered peers, so a plain keyword can
    // never prompt an unregistered session in another project.
    const needle = value.toLowerCase()
    const matches = Object.entries(state.peers).filter(([, peer]) =>
      String(peer?.title ?? "").toLowerCase().includes(needle),
    )
    if (matches.length === 1) found = sessions.find((s) => s.id === matches[0][1].sessionID)
    if (matches.length > 1) {
      throw new Error(`Ambiguous bridge target "${value}". Use the full alias or session ID.`)
    }
  }

  if (!found) {
    throw new Error(`Unknown bridge target "${value}". Use bridge_register or bridge_peers first.`)
  }
  if (found.id === sessionID && allowSelf !== true) {
    throw new Error("Refusing to send to the current session. Pass allowSelf:true only for a deliberate note.")
  }
  return found
}

export default Plugin.define({
  id: "local.session-bridge",
  async setup(ctx: any) {
    await ctx.tool.transform((editor: any) => {
      editor.namespace({
        name: NS,
        description: "Direct, addressed messages between OpenCode sessions on this machine",
      })

      editor.add({
        name: "peers",
        description:
          "List sessions and registered bridge aliases. Use this to find the other session's alias or full ID.",
        input: obj({}),
        options: { namespace: NS, codemode: true },
        execute: async (_input: unknown, toolContext: any) => {
          const [state, sessions] = await Promise.all([readState(), listSessions(ctx)])
          return result({
            current: toolContext.sessionID,
            stateFile: STATE_FILE,
            sessions: sessions.map((s) => ({
              id: s.id,
              title: s.title ?? "",
              agent: s.agent ?? "",
              directory: s.location?.directory ?? "",
              aliases: Object.entries(state.peers)
                .filter(([, peer]) => peer?.sessionID === s.id)
                .map(([alias]) => alias),
            })),
            aliases: state.peers,
          })
        },
      })

      editor.add({
        name: "register",
        description: "Register the current session under a short alias so another session can address it.",
        input: obj(
          {
            alias: text("Short name: letters, digits, dash and underscore, 1-32 characters."),
            replace: bool("Allow replacing an alias already owned by another session. Default false."),
          },
          ["alias"],
        ),
        options: { namespace: NS, codemode: true },
        execute: async (input: any, toolContext: any) => {
          const alias = String(input.alias).toLowerCase().trim()
          if (!ALIAS.test(alias)) throw new Error("Invalid bridge alias. Use 1-32 letters, digits, - or _.")
          const self = await selfSession(ctx, toolContext.sessionID)
          if (!self) throw new Error("Could not resolve the current session; refusing to register a peer.")

          const state = await readState()
          const old = state.peers[alias]
          if (old && old.sessionID !== self.id && input.replace !== true) {
            throw new Error(`Alias "${alias}" is owned by ${old.sessionID}. Pass replace:true to take it over.`)
          }
          state.peers[alias] = {
            sessionID: self.id,
            title: self.title ?? "",
            directory: self.location?.directory,
            time: Date.now(),
          }
          await writeState(state)
          return result({ ok: true, alias, sessionID: self.id, title: self.title ?? "" })
        },
      })

      editor.add({
        name: "send",
        description:
          "Send a message directly to another session. Default delivery is queued, so a running peer is not interrupted.",
        input: obj(
          {
            to: text("Registered alias or full session ID (ses...)."),
            message: text("The message for the other session."),
            mode: {
              type: "string",
              enum: ["queue", "steer", "inbox"],
              description:
                "queue = wait for the peer's current turn, steer = interrupt it, inbox = deliver without waking it.",
            },
            allowSelf: bool("Allow sending to the current session, for a deliberate note. Default false."),
          },
          ["to", "message"],
        ),
        options: { namespace: NS, codemode: true },
        execute: async (input: any, toolContext: any) => {
          const message = String(input.message ?? "")
          if (!message.trim()) throw new Error("bridge_send needs a non-empty `message`.")

          const state = await readState()
          const target = await resolveTarget(ctx, state, input.to, toolContext.sessionID, input.allowSelf)
          const from = await labelFor(ctx, state, toolContext.sessionID)
          const to = await labelFor(ctx, state, target.id)
          const mode = ["queue", "steer", "inbox"].includes(input.mode) ? input.mode : "queue"

          const promptInput: Record<string, unknown> = {
            sessionID: target.id,
            text: `[bridge ${from} -> ${to}] ${message}`,
            delivery: mode === "steer" ? "steer" : "queue",
            metadata: {
              source: "session-bridge",
              fromID: toolContext.sessionID,
              toID: target.id,
              mode,
            },
          }
          if (mode === "inbox") promptInput.resume = false
          const admitted = await ctx.session.prompt(promptInput)

          const entry: Entry = {
            seq: (state.log.at(-1)?.seq ?? 0) + 1,
            time: Date.now(),
            from,
            fromID: toolContext.sessionID,
            to,
            toID: target.id,
            mode,
            message,
            inboxID: admitted?.id,
          }
          state.log = [...state.log, entry].slice(-MAX_LOG)
          await writeState(state)
          return result({
            ok: true,
            seq: entry.seq,
            to,
            sessionID: target.id,
            mode,
            delivered: admitted?.delivery ?? "queue",
            note: mode === "inbox" ? "Stored in the peer's inbox; it wakes on the peer's next run." : undefined,
          })
        },
      })

      editor.add({
        name: "inbox",
        description: "Read recent bridge messages, by default only those addressed to the current session.",
        input: obj({
          limit: integer("Number of recent entries to return. Default 20, maximum 200."),
          onlyMine: bool("Only messages to this session. Default true; set false for the whole bridge log."),
        }),
        options: { namespace: NS, codemode: true },
        execute: async (input: any, toolContext: any) => {
          const { log } = await readState()
          const mine = input.onlyMine === false ? log : log.filter((entry) => entry?.toID === toolContext.sessionID)
          const limit = Math.max(1, Math.min(200, Number(input.limit ?? 20)))
          return result({ count: mine.length, entries: mine.slice(-limit) })
        },
      })
    })
  },
})
