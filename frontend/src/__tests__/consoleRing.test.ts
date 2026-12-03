import { describe, it, expect } from 'vitest';
import { ConsoleRing } from '../shared/consoleRing';
const lines = (...seqs: number[]) => seqs.map(seq => ({seq, text: String(seq), stream: 'stdout'}));
describe('incremental console storage', () => {
  it('appends deltas, evicts the reported prefix, and preserves sequence gaps', () => {
    const ring = new ConsoleRing(4);
    ring.apply({reset: false, trimmed_count: 0, appended: lines(1,3,5)});
    ring.apply({reset: false, trimmed_count: 2, appended: lines(8,13)});
    expect(ring.text()).toBe('5\n8\n13');
    expect(ring.at(0)?.seq).toBe(5);
    ring.apply({reset: false, trimmed_count: 1, appended: []});
    expect(ring.text()).toBe('8\n13');
  });
  it('bounds large bursts and clears before appending a reset delta', () => {
    const ring = new ConsoleRing(3);
    ring.apply({reset: false, trimmed_count: 0, appended: lines(1,2,3,4,5)});
    expect(ring.text()).toBe('3\n4\n5');
    ring.apply({reset: true, trimmed_count: 0, appended: lines(9)});
    expect(ring.text()).toBe('9');
    ring.apply({reset: true, trimmed_count: 0, appended: []});
    expect(ring.length).toBe(0);
    expect(ring.at(0)).toBeUndefined();
  });
});
