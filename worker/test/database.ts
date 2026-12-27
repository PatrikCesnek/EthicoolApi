import { readFileSync } from "node:fs"
import { DatabaseSync, type SQLInputValue } from "node:sqlite"

/** Cloudflare's database is SQLite, so an in-memory one behaves the same for the few calls the Worker uses. */
export function testDatabase(): D1Database & { rows(sql: string): Record<string, unknown>[] } {
  const sqlite = new DatabaseSync(":memory:")
  sqlite.exec(readFileSync(new URL("../schema.sql", import.meta.url), "utf8"))
  const prepare = (sql: string, values: SQLInputValue[] = []) => ({
    bind: (...next: SQLInputValue[]) => prepare(sql, next),
    first: async () => plain(sqlite.prepare(sql).get(...values)) ?? null,
    all: async () => ({ results: sqlite.prepare(sql).all(...values).map(plain) }),
    run: async () => ({ meta: { changes: Number(sqlite.prepare(sql).run(...values).changes) } })
  })
  const batch = async (statements: { all(): Promise<unknown> }[]) => {
    const results = []
    for (const statement of statements) results.push(await statement.all())
    return results
  }
  const rows = (sql: string) => sqlite.prepare(sql).all().map(plain) as Record<string, unknown>[]
  return { prepare, batch, rows } as unknown as ReturnType<typeof testDatabase>
}

/** Node returns rows without a prototype, which strict comparisons treat as different. */
const plain = <T>(row: T): T => (row ? { ...row } : row)
