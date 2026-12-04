import { useEffect, useState } from 'react';
import { release, subscribeAppEvents } from '../../api/tauriClient';

export function useExecutionStates() {
  const [states, setStates] = useState<Record<string, { running: boolean; status: string }>>({});
  useEffect(() => release(subscribeAppEvents(event => {
    if (event.type === 'execution_state_changed') {
      const {tool_id, running, status, exit_code} = event.payload;
      const label = running ? '运行中' : exit_code === 0 ? '执行成功' : status === '已停止' ? '已停止' : '执行失败';
      setStates(previous => ({...previous, [tool_id]: {running, status:label}}));
    }
  })), []);
  return states;
}
