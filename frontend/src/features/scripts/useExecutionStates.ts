import { useEffect, useState } from 'react';
import { release, subscribeAppEvents } from '../../api/tauriClient';

export function useExecutionStates() {
  const [states, setStates] = useState<Record<string, { running: boolean; status: string }>>({});
  useEffect(() => release(subscribeAppEvents(event => {
    if (event.type === 'execution_state_changed') {
      const {tool_id, running, status} = event.payload;
      setStates(previous => ({...previous, [tool_id]: {running, status}}));
    }
  })), []);
  return states;
}
