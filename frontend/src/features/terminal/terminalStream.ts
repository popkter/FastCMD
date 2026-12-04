import { subscribe } from '../../api/tauriClient';

// A PTY can publish its prompt before create_tab returns the new ID to React.
export class TerminalStream {
  private sinks = new Map<string, (data: string) => void>();
  private waiting = new Map<string, string>();
  connect() {
    return subscribe('terminal://data', ({tab_id, data_base64_or_utf8: text}) => {
      const sink = this.sinks.get(tab_id);
      if (sink) sink(text);
      else {
        if (!this.waiting.has(tab_id) && this.waiting.size >= 64) {
          this.waiting.delete(this.waiting.keys().next().value!);
        }
        this.waiting.set(tab_id, ((this.waiting.get(tab_id) ?? '') + text).slice(-262144));
      }
    });
  }
  attach(id: string, sink: (data: string) => void) {
    this.sinks.set(id, sink);
    const pending = this.waiting.get(id);
    if (pending) sink(pending);
    this.waiting.delete(id);
    return () => { this.sinks.delete(id); };
  }
  clear(id: string) {
    this.waiting.delete(id);
  }
}
