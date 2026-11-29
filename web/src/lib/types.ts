export type Label = "LOW" | "MEDIUM" | "HIGH";
export type RunState = "starting" | "bootstrapping" | "running" | "paused" | "ended" | "stopped" | "error";

export interface Status {
  run_id: string;
  state: RunState;
  frame_idx: number;
  timestamp: string;
  fps: number;
  occupancy_raw: number;
  occupancy_smooth: number;
  label: Label | "";
  blob_count: number;
  bg_age_s: number;
  progress: number;
  message: string;
  video_t?: number | null;
  video_duration?: number | null;
  overlay?: boolean;
  zones?: ZoneValue[] | null;
  traffic?: TrafficValue | null;
}

export interface TrackValue { id: number; x: number; y: number; w: number; h: number; kmh: number | null; counted: boolean }

export interface TrafficValue {
  counted: number;
  towards: number;
  away: number;
  flow_per_min: number | null;
  speed_kmh: number | null;
  density_per_km: number | null;
  in_view: number;
  tracks: TrackValue[];
}

export interface ZoneValue { name: string; occupancy_raw: number; occupancy_smooth: number; label: Label | "" }

export interface Values {
  frame_idx: number | null;
  fps: number | null;
  occupancy_raw: number | null;
  occupancy_smooth: number | null;
  label: Label | "" | null;
  blob_count: number | null;
  bg_age_s: number | null;
  video_t: number | null;
  video_duration: number | null;
  overlay: boolean | null;
  zones: ZoneValue[] | null;
  traffic: TrafficValue | null;
}

export interface Job {
  kind: "evaluation" | "ablation";
  name: string;
  running: boolean;
  elapsed_s: number;
  progress: { done: number; total: number; current: string } | null;
  succeeded: boolean | null;
  exit_code: string | null;
  log_tail: string;
}

export interface LiveState {
  status: Status | null;
  values: Values;
  process: {
    running: boolean;
    grabber_running: boolean;
    died: boolean;
    leftover_status: boolean;
    stale_s: number | null;
    exit_code: string | null;
    log_tail: string;
  };
  leftovers: string[];
  frames: Record<string, number>;
  history_version: number;
  config: { mode: "file" | "live"; path: string; loop: boolean; run_id: string; low_max: number; high_min: number } | null;
  ingest: { state?: string; fps?: number; last_frame_ts?: string; message?: string; grabber_exited?: string } | null;
  job: Job | null;
  server_time: number;
}

export interface HistoryRow { t: string; raw: number; smooth: number; label: Label }

export interface Param {
  section: string;
  key: string;
  label: string;
  kind: "int" | "float" | "bool" | "choice";
  min: number;
  max: number;
  step: number;
  choices: (string | number)[];
  help: string;
  extension: boolean;
  default: unknown;
}
export interface Section { key: string; title: string; params: Param[] }
export interface SourceKind { kind: string; label: string; group: "file" | "live"; hint: string; placeholder?: string }
export interface Schema { sections: Section[]; sources: SourceKind[] }

export type Config = Record<string, Record<string, any>> & {
  source: { mode: "file" | "live"; path: string; loop: boolean };
  roi: { x: number[]; y: number[] };
  run: { id: string };
};

export interface Video { path: string; name: string; size_mb: number; has_settings: boolean; duration_s: number | null; fps: number | null; width: number | null; height: number | null }

export interface RunMeta { id: string; name: string; kind: "eval" | "history"; mode: string; current: boolean; mtime: number; source: string; low_max: number; high_min: number }
export interface RunDetail {
  run: RunMeta;
  summary: {
    duration_s: number; mean_occupancy: number; peak_occupancy: number; share: Record<Label, number>; rows: number;
    traffic: { counted: number; peak_flow: number | null; mean_speed: number | null; mean_density: number | null } | null;
  } | null;
  series: { t: string | number; smooth: number; raw: number | null; label: Label; flow: number | null; speed: number | null; density: number | null }[];
  time: "t_s" | "timestamp";
}

export interface Evaluation {
  run: RunMeta;
  label_file: string;
  thresholds: { low_max: number; high_min: number };
  label_file_matches: boolean;
  accuracy: number;
  windows_used: number;
  windows_skipped: number;
  per_class: { label: Label; precision: number; recall: number; support: number }[];
  confusion: { labels: Label[]; matrix: number[][] };
  windows: { start_s: number; end_s: number; truth: Label; predicted: Label | null; seconds: number; mean_occupancy: number | null }[];
  sweep: { cells: { low_max: number; high_min: number; accuracy: number }[]; best: { low_max: number; high_min: number; accuracy: number; ties: number }; current_plain: number | null };
  live_run: boolean;
}

export interface Ablation { name: string; video: string; progress: { done?: number; total?: number; current?: string }; variants: { name: string; description: string; done: boolean }[] }
