// What he says in Bin Run, word for word from the app (Voice.Game in Sources/BinManCore/Voice.swift). Like the
// app's `say`, a remark never repeats the line it gave last time.

import { say } from "../street/lines.js";

export const start = () => say("game.start", [
  "Right. Twenty years of dodging bins. Watch this.",
  "Hold my clipboard. I've been practising.",
  "Stand back. Bin day reflexes, these.",
  "Gloves on, laces tied. Well, I've no laces. Let's go.",
  "Bins in the road? Leave it to me.",
  "One lap of the street. How hard can it be?",
]);

export const PAUSED = "Having a breather.";

/** Not now: the lorry's out. */
export const busy = () => say("game.busy", [
  "Not while the lorry's out. Work first, games after.", "Busy, sorry. Real bins first.", "Hang on, I'm on the clock. After this.",
]);

/** The end of a run. `score` is already worded ("1.24 GB"). */
export function over(verdict, score) {
  switch (verdict) {
    case "faceplant": return say("game.faceplant", [
      "The very first bin. Twenty years, and the very first bin.",
      "Straight into it. Don't tell head office.",
      "That bin wasn't there yesterday. I'm sure of it.",
      "Ow. Right on the lid. Again?",
    ]);
    case "dreadful": return say("game.dreadful", [
      `${score}. The bins are winning.`,
      `Ow. ${score}. That one came out of nowhere.`,
      `${score}. My shell's had worse. Not much worse.`,
      `${score}. Warm-up lap, that. Doesn't count.`,
    ]);
    case "decent": return say("game.decent", [
      `${score}. Not bad for a crab with a bad back.`,
      `${score} hauled. The seagulls are taking notes.`,
      `${score}. Proper effort, that.`,
      `${score}. I'll feel that in my legs tomorrow. All ten of them.`,
    ]);
    default: return say("game.best", [
      `${score}! New best. I'm framing that.`,
      `${score}. Best I've ever done. Don't tell the lorry.`,
      `${score}! Personal best. Twenty years in the making.`,
      `New record: ${score}. Somebody fetch a rosette.`,
    ]);
  }
}
