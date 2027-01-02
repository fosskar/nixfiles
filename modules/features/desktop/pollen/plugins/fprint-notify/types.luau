--!strict
-- Shape of the "cue" state published by service.luau.

export type Cue = {
  kind: string, -- "waiting" | "retry" | "success" | "fail"
  title: string,
  body: string,
  badge: string,
}

return {}
