import { useCallback, useEffect, useState } from "react";
import { listMemories, type Memory } from "./memories";

export function useMemories() {
  const [memories, setMemories] = useState<Memory[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const reload = useCallback(() => {
    listMemories()
      .then((m) => { setMemories(m); setError(null); })
      .catch((e) => setError(e.message));
  }, []);
  useEffect(reload, [reload]);
  return { memories, error, reload };
}
