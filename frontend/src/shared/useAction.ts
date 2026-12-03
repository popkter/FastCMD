import { useRef, useState } from 'react';
import { describeError } from '../api/tauriClient';

export function useAction() {
  const running = useRef(false);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  async function run(action: () => Promise<string | void>) {
    if (running.current) return;
    running.current = true;
    setBusy(true);
    setMessage('');
    try {
      const result = await action();
      if (result) setMessage(result);
    } catch (error) {
      setMessage(describeError(error));
    } finally {
      running.current = false;
      setBusy(false);
    }
  }
  return { busy, message, run };
}
