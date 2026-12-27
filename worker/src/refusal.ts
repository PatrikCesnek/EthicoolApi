/** A request that is answered with an error status. The message is only for developers. */
export class Refusal extends Error {
  readonly status: 400 | 401 | 403 | 404 | 413 | 429

  constructor(status: Refusal["status"], message: string) {
    super(message)
    this.status = status
  }
}
