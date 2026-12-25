import { BoundedCache } from "./bounded-cache.mjs";

// Per process or Worker isolate. Cache hits and joiners never spend upstream quota.
export class QueryGate {
  #cache;
  #pending = new Map();
  #starts = [];
  #failures = 0;
  #retryAt = 0;
  constructor({ ttl, limit = 30, concurrency = 5, now = Date.now }) {
    Object.assign(this, { ttl, limit, concurrency, now });
    this.#cache = new BoundedCache(150, now);
  }
  async run(key, query) {
    const now = this.now();
    const hit = this.#cache.get(key);
    if (hit) return { value: hit.value, cached: true };
    if (this.#pending.has(key)) return this.#pending.get(key);
    if (now < this.#retryAt) throw new QueryError("circuit_open");
    this.#starts = this.#starts.filter(t => now - t < 60_000);
    if (this.#pending.size >= this.concurrency || this.#starts.length >= this.limit)
      throw new QueryError("rate_limited");
    this.#starts.push(now);
    const task = Promise.resolve().then(query).then(value => {
      this.#cache.set(key, { value, expiresAt: this.now() + this.ttl });
      this.#failures = 0;
      return { value, cached: false };
    }, error => {
      if (++this.#failures >= 3 || error.code === "rate_limited") {
        this.#retryAt = this.now() + 30_000;
        this.#failures = 0;
      }
      throw error;
    }).finally(() => this.#pending.delete(key));
    this.#pending.set(key, task);
    return task;
  }
}

export class QueryError extends Error {
  constructor(code) { super(code); this.code = code; }
}
export function diagnostic(provider, error) {
  const status = error instanceof QueryError ? error.code
    : error.name === "TimeoutError" ? "timeout" : "failed";
  return { provider, status };
}
