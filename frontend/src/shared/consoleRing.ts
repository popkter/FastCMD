import type { ConsoleDelta, ConsoleLine } from '../api/types';

export class ConsoleRing {
  private slots: (ConsoleLine | undefined)[] = [];
  private head = 0;
  length = 0;
  constructor(readonly capacity = 10_000) {
    if (!Number.isSafeInteger(capacity) || capacity < 1) throw new Error('Invalid console capacity');
  }
  at(index: number) {
    return index >= 0 && index < this.length ? this.slots[(this.head + index) % this.capacity] : undefined;
  }
  apply(delta: Pick<ConsoleDelta, 'reset' | 'trimmed_count' | 'appended'>) {
    if (delta.reset) { this.slots = []; this.head = 0; this.length = 0; }
    const trim = Math.min(this.length, delta.trimmed_count);
    for (let i = 0; i < trim; i++) this.slots[(this.head + i) % this.capacity] = undefined;
    this.head = (this.head + trim) % this.capacity;
    this.length -= trim;
    for (const line of delta.appended) {
      this.slots[(this.head + this.length) % this.capacity] = line;
      if (this.length === this.capacity) this.head = (this.head + 1) % this.capacity;
      else this.length++;
    }
  }
  text() { return Array.from({length: this.length}, (_, i) => this.at(i)!.text).join('\n'); }
}
