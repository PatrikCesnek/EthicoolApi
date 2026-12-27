type Decoded = string | Uint8Array<ArrayBuffer> | Decoded[] | Map<string, Decoded>

/** Reads the part of CBOR that App Attest uses: texts, bytes, lists and maps with text keys. */
export function decode(data: Uint8Array<ArrayBuffer>): Map<string, Decoded> {
  let position = 0

  const take = (count: number): Uint8Array<ArrayBuffer> => {
    if (position + count > data.length) throw new Error("Data ends too early")
    position += count
    return data.slice(position - count, position)
  }

  const read = (depth: number): Decoded => {
    if (depth > 4) throw new Error("Nested too deep")
    const [first = 0] = take(1)
    const info = first & 0x1f
    if (info > 25) throw new Error("Unsupported length")
    const length = info < 24 ? info : take(info === 24 ? 1 : 2).reduce((sum, byte) => sum * 256 + byte, 0)
    switch (first >> 5) {
      case 2: return take(length)
      case 3: return new TextDecoder("utf-8", { fatal: true }).decode(take(length))
      case 4: return Array.from({ length }, () => read(depth + 1))
      case 5: return new Map(Array.from({ length }, () => {
        const key = read(depth + 1)
        if (typeof key !== "string") throw new Error("Unsupported key")
        return [key, read(depth + 1)]
      }))
      default: throw new Error("Unsupported type")
    }
  }

  const result = read(0)
  if (!(result instanceof Map) || position !== data.length) throw new Error("Expected one map")
  return result
}
