import { useCallback, useEffect, useRef, useState } from 'react';
import { reportError } from '../api/tauriClient';

// The key identifies the query. Ignore older responses after navigation or refresh.
export function useLoad<T>(key: string, query: () => Promise<T>, initial: T) {
  const [value, setValue] = useState<T>(initial);
  const [generation, refresh] = useState(0);
  const current = useRef(query);
  current.current = query;
  useEffect(() => {
    let active = true;
    current.current().then(result => { if (active) setValue(result); })
      .catch(error => { if (active) reportError(error); });
    return () => { active = false; };
  }, [key, generation]);
  const reload = useCallback(() => refresh(n => n + 1), []);
  return [value, reload] as const;
}
