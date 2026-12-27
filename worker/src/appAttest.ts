import { decode } from "./cbor.ts"
import { child, elements, rawSignature, type Element } from "./der.ts"
import { bytes, fromBase64, isSame, joined, toBase64 } from "./encoding.ts"
import { Refusal } from "./refusal.ts"

type Data = Uint8Array<ArrayBuffer>

/** The public key of "Apple App Attestation Root CA", from apple.com/certificateauthority. */
export const appleRootKey =
  "MHYwEAYHKoZIzj0CAQYFK4EEACIDYgAERTHhmLW07ATaFQIEVwTtT4dyctdhNbJhFs/Ii2FdCgAHGbpphY3+d8qjuDngIN3WVhQUBHAoMeQ/cLiP1sOUtgjqK9auYen1mMEvRq9Sk3Jm5X8U62H+xTD3FE9TgS41"

const nonceExtension = "2a864886f763640802"
const constraintsExtension = "551d13"
const productionEnvironment = joined(bytes("appattest"), new Uint8Array(7))
const curves = {
  "2a8648ce3d030107": { name: "P-256", size: 32 },
  "2b81040022": { name: "P-384", size: 48 }
} as const
const hashes = { "2a8648ce3d040302": "SHA-256", "2a8648ce3d040303": "SHA-384" } as const

export interface Attestation {
  attestation: string
  keyId: string
  clientDataHash: Data
  appId: string
  now: Date
}

/**
 * Checks Apple's proof that a key was made by the real app on a real device. Returns the public key.
 * Steps: developer.apple.com/documentation/devicecheck/validating-apps-that-connect-to-your-server
 */
export async function verifyAttestation(input: Attestation, rootKey = appleRootKey): Promise<string> {
  return refusingErrors(async () => {
    const object = decode(required(fromBase64(input.attestation)))
    const statement = object.get("attStmt")
    const authData = data(object.get("authData"))
    require(object.get("fmt") === "apple-appattest" && statement instanceof Map, "format")
    const chain = statement.get("x5c")
    require(Array.isArray(chain) && chain.length === 2, "certificates")
    const leaf = certificate(data(chain[0]))
    const intermediate = certificate(data(chain[1]))

    await requireSigned(intermediate, required(fromBase64(rootKey)))
    require(intermediate.isAuthority, "authority")
    await requireSigned(leaf, intermediate.publicKeyInfo)
    for (const { from, until } of [leaf, intermediate]) require(from <= input.now && input.now <= until, "date")

    const nonce = await sha256(authData, input.clientDataHash)
    require(leaf.nonce !== undefined && isSame(leaf.nonce, nonce), "nonce")

    const publicKey = leaf.publicKey
    const keyId = required(fromBase64(input.keyId))
    require(isSame(await sha256(publicKey), keyId), "key")
    // Base64 allows several spellings of the same bytes. Each would count as another phone.
    require(input.keyId === toBase64(keyId), "key")
    require(isSame(authData.slice(0, 32), await sha256(bytes(input.appId))), "app")
    require(counter(authData) === 0, "counter")
    require(isSame(authData.slice(37, 53), productionEnvironment), "environment")
    require(authData[53] === 0 && authData[54] === 32 && isSame(authData.slice(55, 87), keyId), "credential")
    return toBase64(publicKey)
  })
}

export interface Assertion {
  assertion: string
  publicKey: string
  clientData: string
  appId: string
}

/** Checks that a request was signed by the key and returns how often the key was used. The caller must see to it that this number grows. */
export async function verifyAssertion(input: Assertion): Promise<number> {
  return refusingErrors(async () => {
    const object = decode(required(fromBase64(input.assertion)))
    const authData = data(object.get("authenticatorData"))
    require(isSame(authData.slice(0, 32), await sha256(bytes(input.appId))), "app")

    const key = await crypto.subtle.importKey(
      "raw", required(fromBase64(input.publicKey)), { name: "ECDSA", namedCurve: "P-256" }, false, ["verify"]
    )
    const nonce = await sha256(authData, await sha256(bytes(input.clientData)))
    const signature = rawSignature(data(object.get("signature")), 32)
    require(await crypto.subtle.verify({ name: "ECDSA", hash: "SHA-256" }, key, signature, nonce), "signature")
    return counter(authData)
  })
}

interface Certificate {
  signed: Data
  hash: string
  signature: Data
  from: Date
  until: Date
  publicKeyInfo: Data
  publicKey: Data
  isAuthority: boolean
  nonce: Data | undefined
}

function certificate(der: Data): Certificate {
  const [outer, ...rest] = elements(der)
  require(outer !== undefined && rest.length === 0, "certificate")
  const [body, algorithm, signature] = elements(outer.content)
  // Version, serial number, algorithm, issuer, validity, subject, public key, then optional parts.
  const fields = elements(required(body).content)
  const [from, until] = elements(required(fields[4]).content).map(date)
  const publicKeyInfo = required(fields[6])
  const extensions = new Map(elements(child(fields.find(({ tag }) => tag === 0xa3), 0).content).map((extension) => {
    const parts = elements(extension.content)
    return [identifier(parts[0]), required(parts.at(-1)).content]
  }))
  const nonce = extensions.get(nonceExtension)
  const constraints = extensions.get(constraintsExtension)
  return {
    signed: required(body).whole,
    hash: required(hashes[identifier(child(algorithm, 0)) as keyof typeof hashes]),
    signature: bits(signature),
    from: required(from),
    until: required(until),
    publicKeyInfo: publicKeyInfo.whole,
    publicKey: bits(child(publicKeyInfo, 1)),
    isAuthority: constraints !== undefined && elements(required(elements(constraints)[0]).content)[0]?.content[0] === 0xff,
    nonce: nonce && child(child(elements(nonce)[0], 0), 0).content
  }
}

async function requireSigned(certificate: Certificate, issuerKeyInfo: Data): Promise<void> {
  const algorithm = child(elements(issuerKeyInfo)[0], 0)
  const curve = required(curves[identifier(child(algorithm, 1)) as keyof typeof curves])
  const key = await crypto.subtle.importKey("spki", issuerKeyInfo, { name: "ECDSA", namedCurve: curve.name }, false, ["verify"])
  const signature = rawSignature(certificate.signature, curve.size)
  const isValid = await crypto.subtle.verify({ name: "ECDSA", hash: certificate.hash }, key, signature, certificate.signed)
  require(isValid, "chain")
}

const identifier = (element: Element | undefined): string =>
  Array.from(required(element).content, (byte) => byte.toString(16).padStart(2, "0")).join("")

/** A bit string starts with the number of unused bits, which is 0 for keys and signatures. */
const bits = (element: Element | undefined): Data => required(element).content.slice(1)

/** `YYMMDDhhmmssZ`, or with a four-digit year. */
function date({ tag, content }: Element): Date {
  const text = String.fromCharCode(...content)
  const full = tag === 0x17 ? `20${text}` : text
  const parts = /^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)Z$/.exec(full)
  require(parts !== null, "date")
  const [, year, month, day, hour, minute, second] = parts
  return new Date(`${year}-${month}-${day}T${hour}:${minute}:${second}Z`)
}

const counter = (authData: Data): number => {
  require(authData.length >= 37, "length")
  return new DataView(authData.buffer).getUint32(33)
}

const sha256 = async (...parts: Data[]): Promise<Data> =>
  new Uint8Array(await crypto.subtle.digest("SHA-256", joined(...parts)))

const data = (value: unknown): Data => {
  require(value instanceof Uint8Array, "bytes")
  return value as Data
}

function required<T>(value: T | undefined | null): T {
  if (value === undefined || value === null) throw new Error("Missing part")
  return value
}

function require(condition: boolean, what: string): asserts condition {
  if (!condition) throw new Error(`Wrong ${what}`)
}

/** Whatever is wrong with the proof, the answer is the same. */
async function refusingErrors<T>(check: () => Promise<T>): Promise<T> {
  try {
    return await check()
  } catch (error) {
    throw new Refusal(401, `Not the real app: ${error instanceof Error ? error.message : "unknown"}`)
  }
}
