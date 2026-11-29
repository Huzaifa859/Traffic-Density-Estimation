import { createContext, useContext, useEffect, useRef, useState, type ReactNode } from "react";
import type { HistoryRow, LiveState } from "./types";

interface LiveContext {
  live: LiveState | null;
  history: HistoryRow[];
  connected: boolean;
}

const Ctx = createContext<LiveContext>({ live: null, history: [], connected: false });

/** One WebSocket to the server's live hub, reconnecting with backoff. */
export function LiveProvider({ children }: { children: ReactNode }) {
  const [live, setLive] = useState<LiveState | null>(null);
  const [history, setHistory] = useState<HistoryRow[]>([]);
  const [connected, setConnected] = useState(false);
  const retry = useRef(0);

  useEffect(() => {
    let ws: WebSocket | null = null;
    let timer: number | undefined;
    let closed = false;

    const open = () => {
      const proto = location.protocol === "https:" ? "wss" : "ws";
      ws = new WebSocket(`${proto}://${location.host}/api/live`);
      ws.onopen = () => { retry.current = 0; setConnected(true); };
      ws.onmessage = (ev) => {
        const msg = JSON.parse(ev.data);
        if (msg.type === "live") setLive(msg as LiveState);
        else if (msg.type === "history") setHistory(msg.rows as HistoryRow[]);
      };
      ws.onclose = () => {
        setConnected(false);
        if (closed) return;
        const delay = Math.min(5000, 400 * 2 ** retry.current++);
        timer = window.setTimeout(open, delay);
      };
      ws.onerror = () => ws?.close();
    };
    open();
    return () => { closed = true; window.clearTimeout(timer); ws?.close(); };
  }, []);

  return <Ctx.Provider value={{ live, history, connected }}>{children}</Ctx.Provider>;
}

export const useLive = () => useContext(Ctx);

/** High-level run phase used across the UI. */
export type Phase = "idle" | "starting" | "bootstrapping" | "running" | "paused" | "ended" | "stopped" | "error" | "died";

export function phaseOf(live: LiveState | null): Phase {
  if (!live) return "idle";
  const s = live.status?.state;
  const running = live.process.running;
  if (live.process.died) return "died";
  if (running && (!s || s === "starting")) return "starting";
  if (running && s === "bootstrapping") return "bootstrapping";
  if (running && s === "paused") return "paused";
  if (running && s === "running") return "running";
  if (s === "error") return "error";
  if (s === "ended") return "ended";
  if (s === "stopped" || live.process.leftover_status) return "stopped";
  return running ? "running" : "idle";
}
