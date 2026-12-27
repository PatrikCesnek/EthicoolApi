/** One element of a certificate (ASN.1 DER). */
export interface Element {
  tag: number
  content: Uint8Array<ArrayBuffer>
  /** The element including its header, which is what signatures cover. */
  whole: Uint8Array<ArrayBuffer>
}

/** Splits data into its elements. Throws when a length points outside of the data. */
export function elements(data: Uint8Array<ArrayBuffer>): Element[] {
  const result: Element[] = []
  let position = 0
  while (position < data.length) {
    const tag = at(data, position)
    let start = position + 2
    let length = at(data, position + 1)
    if (length === 0x80 || length > 0x82) throw new Error("Unsupported length")
    if (length >= 0x81) {
      const size = length - 0x80
      length = 0
      for (let index = 0; index < size; index++) length = length * 256 + at(data, start + index)
      start += size
    }
    const end = start + length
    if (end > data.length) throw new Error("Broken length")
    result.push({ tag, content: data.slice(start, end), whole: data.slice(position, end) })
    position = end
  }
  return result
}

export function child(parent: Element | undefined, index: number): Element {
  const element = parent && elements(parent.content)[index]
  if (!element) throw new Error("Missing element")
  return element
}

/** Turns an ECDSA signature from the certificate form into the fixed-length form WebCrypto expects. */
export function rawSignature(signature: Uint8Array<ArrayBuffer>, size: number): Uint8Array<ArrayBuffer> {
  const [sequence, ...rest] = elements(signature)
  if (!sequence || rest.length > 0) throw new Error("Broken signature")
  const result = new Uint8Array(size * 2)
  for (const index of [0, 1]) {
    const number = child(sequence, index).content
    const digits = number.slice(number.findIndex((byte) => byte !== 0))
    if (digits.length > size) throw new Error("Broken signature")
    result.set(digits, size * (index + 1) - digits.length)
  }
  return result
}

function at(data: Uint8Array, index: number): number {
  const byte = data[index]
  if (byte === undefined) throw new Error("Data ends too early")
  return byte
}
