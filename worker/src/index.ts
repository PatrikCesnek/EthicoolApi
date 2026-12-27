import { verifyAssertion, verifyAttestation } from "./appAttest.ts"
import { bytes, isSame, signed } from "./encoding.ts"
import { Refusal } from "./refusal.ts"
import { record } from "./rules.ts"
import { confirm, list, suggest, type Sender } from "./suggestions.ts"

export interface Env {
  DB: D1Database
  /** Team and bundle id of the app. */
  APP_ID: string
  VOTE_SECRET: string
  ROBOT_KEY: string
}

const challengeLifetime = 5 * 60 * 1000
const maximumBodyLength = 20_000

export default {
  fetch: (request, env) => handle(request, env, new Date())
} satisfies ExportedHandler<Env>

export async function handle(request: Request, env: Env, now: Date, rootKey?: string): Promise<Response> {
  try {
    return await route(request, env, now, rootKey)
  } catch (error) {
    if (error instanceof Refusal) return answer(error.status, { error: error.message })
    // Never log requests: they could reveal who suggested what.
    console.error(error instanceof Error ? error.message : "Unknown error")
    return answer(500, { error: "Please try again later" })
  }
}

async function route(request: Request, env: Env, now: Date, rootKey?: string): Promise<Response> {
  const { pathname } = new URL(request.url)
  switch (`${request.method} ${pathname}`) {
    case "GET /v1/challenge":
      return answer(200, { challenge: await newChallenge(env, now) })

    case "GET /v1/suggestions":
      await requireRobot(request, env)
      return answer(200, { suggestions: await list(env.DB) })

    case "POST /v1/devices":
      await register(env, json(await body(request)), now, rootKey)
      return answer(204)

    case "POST /v1/suggestions": {
      const text = await body(request)
      await suggest(env.DB, await sender(request, env, pathname, text, now), json(text), now)
      return answer(201)
    }
    case "POST /v1/confirmations": {
      const text = await body(request)
      await confirm(env.DB, await sender(request, env, pathname, text, now), json(text), now)
      return answer(204)
    }
    default:
      throw new Refusal(404, "Nothing here")
  }
}

async function register(env: Env, input: unknown, now: Date, rootKey?: string): Promise<void> {
  const { keyId, attestation, challenge } = record(input)
  if (typeof keyId !== "string" || typeof attestation !== "string" || typeof challenge !== "string") {
    throw new Refusal(400, "Expected keyId, attestation and challenge")
  }
  await requireChallenge(env, challenge, now)
  const clientDataHash = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes(challenge)))
  const publicKey = await verifyAttestation({ attestation, keyId, clientDataHash, appId: env.APP_ID, now }, rootKey)
  // An existing phone keeps its counter, otherwise old requests would become valid again.
  await env.DB.prepare("INSERT INTO devices (key_id, public_key, counter) VALUES (?, ?, 0) ON CONFLICT DO NOTHING")
    .bind(keyId, publicKey).run()
}

/** Makes sure that the request was signed by a registered phone, for exactly this address and content, and is new. */
async function sender(request: Request, env: Env, path: string, text: string, now: Date): Promise<Sender> {
  const keyId = request.headers.get("x-key-id") ?? ""
  const challenge = request.headers.get("x-challenge") ?? ""
  await requireChallenge(env, challenge, now)
  const device = await env.DB.prepare("SELECT public_key FROM devices WHERE key_id = ?")
    .bind(keyId).first<{ public_key: string }>()
  if (!device) throw new Refusal(401, "Unknown phone")

  const counter = await verifyAssertion({
    assertion: request.headers.get("x-assertion") ?? "",
    publicKey: device.public_key,
    clientData: `POST ${path}\n${challenge}\n${text}`,
    appId: env.APP_ID
  })
  // One statement, so two copies of a request arriving together cannot both pass.
  const { meta } = await env.DB.prepare("UPDATE devices SET counter = ?1 WHERE key_id = ?2 AND counter < ?1")
    .bind(counter, keyId).run()
  if (meta.changes !== 1) throw new Refusal(401, "Already used")
  return { keyId, country: request.cf?.country as string | undefined, secret: env.VOTE_SECRET }
}

/** `<valid until>.<random>.<code>`. Signed instead of stored, which saves a database write per request. */
async function newChallenge(env: Env, now: Date): Promise<string> {
  const text = `${now.getTime() + challengeLifetime}.${crypto.randomUUID()}`
  return `${text}.${await signed(env.VOTE_SECRET, `challenge ${text}`)}`
}

async function requireChallenge(env: Env, challenge: string, now: Date): Promise<void> {
  const [until = "", random = "", code = ""] = challenge.split(".")
  const expected = await signed(env.VOTE_SECRET, `challenge ${until}.${random}`)
  if (!isSame(bytes(code), bytes(expected)) || !(now.getTime() < Number(until))) throw new Refusal(401, "Challenge expired")
}

async function requireRobot(request: Request, env: Env): Promise<void> {
  // Comparing codes instead of the keys hides their length too.
  const given = await signed(env.VOTE_SECRET, request.headers.get("authorization") ?? "")
  const expected = await signed(env.VOTE_SECRET, `Bearer ${env.ROBOT_KEY}`)
  if (!env.ROBOT_KEY || !isSame(bytes(given), bytes(expected))) throw new Refusal(401, "Only for the robot")
}

async function body(request: Request): Promise<string> {
  if (Number(request.headers.get("content-length")) > maximumBodyLength) throw new Refusal(413, "Too long")
  const text = await request.text()
  if (text.length > maximumBodyLength) throw new Refusal(413, "Too long")
  return text
}

function json(text: string): unknown {
  try {
    return JSON.parse(text)
  } catch {
    throw new Refusal(400, "Expected JSON")
  }
}

const answer = (status: number, content?: object): Response =>
  new Response(content ? JSON.stringify(content) : null, {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store" }
  })
