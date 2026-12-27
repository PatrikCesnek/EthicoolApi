import { bytes, joined, toBase64 } from "../src/encoding.ts"

type Data = Uint8Array<ArrayBuffer>
type Curve = "P-256" | "P-384"

// ---- Just enough DER and CBOR writing to imitate Apple.
const der = (tag: number, ...parts: Data[]): Data => {
  const content = joined(...parts)
  const { length } = content
  const size = length < 0x80 ? [length] : length < 0x100 ? [0x81, length] : [0x82, length >> 8, length & 0xff]
  return joined(new Uint8Array([tag, ...size]), content)
}
const sequence = (...parts: Data[]) => der(0x30, ...parts)
const oid = (hex: string) => der(0x06, Uint8Array.from(hex.match(/../g) ?? [], (byte) => parseInt(byte, 16)))
const time = (text: string) => der(0x17, bytes(text))
const bitString = (data: Data) => der(0x03, new Uint8Array([0]), data)

const cbor = (value: unknown): Data => {
  const head = (type: number, length: number) =>
    new Uint8Array(length < 24 ? [type << 5 | length] : [type << 5 | 25, length >> 8, length & 0xff])
  if (typeof value === "string") return joined(head(3, value.length), bytes(value))
  if (value instanceof Uint8Array) return joined(head(2, value.length), value)
  if (Array.isArray(value)) return joined(head(4, value.length), ...value.map(cbor))
  const entries = Object.entries(value as object)
  return joined(head(5, entries.length), ...entries.flatMap(([key, item]) => [cbor(key), cbor(item)]))
}

const sha256 = async (...parts: Data[]) => new Uint8Array(await crypto.subtle.digest("SHA-256", joined(...parts)))
const newKey = (curve: Curve) => crypto.subtle.generateKey({ name: "ECDSA", namedCurve: curve }, true, ["sign", "verify"])
const publicPart = async (key: CryptoKeyPair, format: "raw" | "spki") =>
  new Uint8Array(await crypto.subtle.exportKey(format, key.publicKey) as ArrayBuffer)

/** Signs and writes the signature the way certificates and the Secure Enclave do. */
async function sign(key: CryptoKeyPair, hash: string, content: Data): Promise<Data> {
  const raw = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash }, key.privateKey, content))
  const number = (part: Data) => {
    const digits = part.slice(part.findIndex((byte) => byte !== 0))
    return der(0x02, (digits[0] ?? 0) > 0x7f ? new Uint8Array([0]) : new Uint8Array(), digits)
  }
  return sequence(number(raw.slice(0, raw.length / 2)), number(raw.slice(raw.length / 2)))
}

async function certificate(subject: CryptoKeyPair, issuer: CryptoKeyPair, isAuthority: boolean, nonce?: Data): Promise<Data> {
  const algorithm = sequence(oid("2a8648ce3d040303"))
  const constraints = sequence(oid("551d13"), der(0x04, sequence(...(isAuthority ? [der(0x01, new Uint8Array([0xff]))] : []))))
  const nonceExtension = nonce && sequence(oid("2a864886f763640802"), der(0x04, sequence(der(0xa1, der(0x04, nonce)))))
  const body = sequence(
    der(0xa0, der(0x02, new Uint8Array([2]))), der(0x02, new Uint8Array([1])), algorithm, sequence(),
    sequence(time("260101000000Z"), time("270101000000Z")), sequence(), await publicPart(subject, "spki"),
    der(0xa3, sequence(constraints, ...(nonceExtension ? [nonceExtension] : [])))
  )
  return sequence(body, algorithm, bitString(await sign(issuer, "SHA-384", body)))
}

/** Plays Apple and an iPhone, so tests can also make proofs that are wrong in exactly one point. */
export class FakePhone {
  readonly key: CryptoKeyPair
  readonly publicKey: Data
  readonly keyId: string
  readonly rootKey: string
  private readonly root: CryptoKeyPair
  private counter = 0

  private constructor(key: CryptoKeyPair, publicKey: Data, keyId: string, root: CryptoKeyPair, rootKey: string) {
    this.key = key
    this.publicKey = publicKey
    this.keyId = keyId
    this.root = root
    this.rootKey = rootKey
  }

  static async make(): Promise<FakePhone> {
    const key = await newKey("P-256")
    const root = await newKey("P-384")
    const publicKey = await publicPart(key, "raw")
    return new FakePhone(key, publicKey, toBase64(await sha256(publicKey)), root, toBase64(await publicPart(root, "spki")))
  }

  /** For the load test, which registers the phones in one run and uses them in the next. */
  async save(): Promise<string> {
    return JSON.stringify(await crypto.subtle.exportKey("jwk", this.key.privateKey))
  }

  static async load(saved: string): Promise<FakePhone> {
    const jwk = JSON.parse(saved) as JsonWebKey
    const { d: _, ...open } = jwk
    const algorithm = { name: "ECDSA", namedCurve: "P-256" }
    const key = {
      privateKey: await crypto.subtle.importKey("jwk", jwk, algorithm, true, ["sign"]),
      publicKey: await crypto.subtle.importKey("jwk", { ...open, key_ops: ["verify"] }, algorithm, true, ["verify"])
    }
    const publicKey = await publicPart(key, "raw")
    return new FakePhone(key, publicKey, toBase64(await sha256(publicKey)), key, "")
  }

  async attest(appId: string, clientDataHash: Data, wrong: {
    root?: CryptoKeyPair, environment?: string, counter?: number, isAuthority?: boolean, credential?: Data
  } = {}): Promise<string> {
    const keyHash = await sha256(this.publicKey)
    const authData = joined(
      await sha256(bytes(appId)), new Uint8Array([0x40, 0, 0, 0, wrong.counter ?? 0]),
      bytes(wrong.environment ?? "appattest\0\0\0\0\0\0\0"), new Uint8Array([0, 32]), wrong.credential ?? keyHash
    )
    const intermediate = await newKey("P-384")
    const x5c = [
      await certificate(this.key, intermediate, false, await sha256(authData, clientDataHash)),
      await certificate(intermediate, wrong.root ?? this.root, wrong.isAuthority ?? true)
    ]
    return toBase64(cbor({ fmt: "apple-appattest", attStmt: { x5c, receipt: new Uint8Array(5) }, authData }))
  }

  async assert(appId: string, clientData: string, counter = ++this.counter): Promise<string> {
    const count = new Uint8Array(4)
    new DataView(count.buffer).setUint32(0, counter)
    const authData = joined(await sha256(bytes(appId)), new Uint8Array([0x40]), count)
    const nonce = await sha256(authData, await sha256(bytes(clientData)))
    return toBase64(cbor({ signature: await sign(this.key, "SHA-256", nonce), authenticatorData: authData }))
  }

  static otherRoot(): Promise<CryptoKeyPair> { return newKey("P-384") }
}
