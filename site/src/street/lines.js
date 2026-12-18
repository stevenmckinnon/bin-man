// What he says on the website. Almost all of it is borrowed word for word from the app
// (Sources/BinManCore/Voice.swift); the demo-only lines are marked. Like the app's `say`, a remark never
// repeats the line it gave last time.

const last = new Map();
export function say(key, options) {
  if (options.length === 1) return options[0];
  const previous = last.get(key);
  const pool = options.filter((o) => o !== previous);
  const pick = pool[Math.floor(Math.random() * pool.length)];
  last.set(key, pick);
  return pick;
}

/** Sizes the way macOS's Finder writes them (decimal, one decimal place under 100). */
export function bytes(n) {
  if (n <= 0) return "Empty";
  const units = ["bytes", "KB", "MB", "GB", "TB"];
  let i = 0, v = n;
  while (v >= 1000 && i < units.length - 1) { v /= 1000; i++; }
  if (i === 0) return `${Math.round(v)} bytes`;
  return `${v >= 100 ? Math.round(v) : v.toFixed(1).replace(/\.0$/, "")} ${units[i]}`;
}
const things = (n) => (n === 1 ? "1 thing" : `${n} things`);
const cap = (s) => s[0].toUpperCase() + s.slice(1);

export function greeting(hour) {
  if (hour >= 5 && hour < 12) return say("hello", [
    "Morning! Bins out? Let's have a rummage.", "Morning. Kettle's on, gloves are on.",
    "Morning. First bin of the day is always the best.", "Morning! Clipboard's ready. Let's see the damage.",
  ]);
  if (hour >= 12 && hour < 18) return say("hello", [
    "Afternoon. Kettle's on, let's see what's piled up.", "Afternoon. Lovely day for a rummage.",
    "Afternoon! Twenty years and I still like this bit.", "Afternoon. Quiet street. Perfect for a rummage.",
  ]);
  if (hour >= 18 && hour < 23) return say("hello", [
    "Evening shift, is it? Right then, gloves on.", "Evening. Streetlights are on, so am I.",
    "Evening. The cat's out on the wall. Must be round time.", "Evening round. My favourite. Fewer seagulls.",
  ]);
  return say("hello", [
    "Small hours. Even the seagulls have gone to bed.", "Night shift. Just us and the foxes.",
    "Up late? Me too. Occupational hazard.", "Burning the midnight oil? I'll get my torch.",
  ]);
}

// Lifting a lid: his opinion (Voice.binOpinion), with the demo's pretend size worked in.
export function lid(id, size) {
  const s = bytes(size);
  switch (id) {
    case "caches": return say(id, [`Crumbs. ${s} of 'em. Apps bake fresh ones.`, `Caches: ${s}. I could do these in my sleep. Have done, once.`, `Crumbs. ${s}. Safe as houses.`]);
    case "logs": return say(id, [`Old diaries. ${s}. Nobody reads them unless something's broken.`, `Logs: ${s} of "all fine, all fine, all fine".`]);
    case "xcode": return say(id, [`Ooh. ${s} in Xcode. DerivedData again. Never learns.`, `${s} of builder's rubble (DerivedData). It grows back, you know. Like weeds.`]);
    case "packages": return say(id, [`Package caches: ${s}. They'll download again if anyone needs them.`, `${s} of npm, pip and Homebrew. Spare parts for the spare parts.`]);
    case "aitools": return say(id, [`Head office's old radios: ${s} of Claude Code builds it's done with, and editor crumbs. Safe to bin.`, `The AI lot: ${s}. Old Claude Code builds and editor caches. Never the one in use.`]);
    case "projects": return say(id, [`Old projects, ${s}. Have a look: you'll need the internet to get any of it back.`, `${s} in projects nobody's touched. The files that rebuild it are right beside it.`]);
    case "leftovers": return say(id, ["Apps that moved out and left a cupboard full. Crumbs can go; check their papers first.", "No forwarding address, this lot. Caches are safe enough; settings are your call.", "Moved out. If you're ever having one of these apps back, keep its data."]);
    case "downloads": return say(id, [`The porch pile. ${s} of installers, zips and that PDF. Have a look.`, `${s} of downloads nobody's opened in months. Your call, these.`]);
    case "bigfiles": return say(id, [`${s} of big lumps nobody's touched in ages. Could be treasure. Check first.`, `The heavy stuff: ${s}. Lift with your knees, and look before you bin.`]);
    case "backups": return say(id, [`The attic. ${s}. Might be the only copy, so look properly.`, `${s} of old backups. Check there's a newer copy before anything goes.`]);
    case "trash": return say(id, [`The skip. ${s} in your Trash already. Emptying it is for good.`, `Your Trash: ${s}. Empty it and the space is properly yours.`]);
    default: return "";
  }
}

// Demo-only: he won't put the Trash on the kerb (the app never does either).
export const trashTick = () => say("trashTick", [
  "That's already in the skip. Emptying it is its own job, and I always ask first.",
  "Can't put the skip on the kerb. It's already the skip.",
]);

export const putOut = (count, kerb) => (count === 1
  ? say("putOut1", ["On the kerb. Nothing's moved yet, mind.", "Out it goes. Well, out to the kerb. Still all there.", `Bagged and on the kerb. ${bytes(kerb)} out so far.`, "Right, that's out. Change your mind and just untick it.", "On the kerb. Safe as houses till collection."])
  : say("putOutN", [`${cap(things(count))} out on the kerb. ${bytes(kerb)} waiting for the lorry.`, `Lugged ${things(count)} out. Nothing's binned till you say "Collect".`, `${cap(things(count))} bagged up. ${bytes(kerb)} waiting by the kerb.`, `Out they go: ${things(count)} on the kerb, nothing moved yet.`]));

export const takenBackIn = () => say("takenBackIn", [
  "Back indoors it goes. No harm done.", "Fair enough, back in the house.", "Off the kerb. Your call, always.",
  "Changed your mind? Fair. It's back in.", "In it comes. No harm, no foul.",
]);

export const kerbEmpty = () => say("kerbEmpty", [
  "Kerb's empty. Tick something and I'll carry it out.", "Kerb's bare. The seagulls are very disappointed.",
  "Nothing out. Tick what can go and I'll do the lugging.",
]);

export const collecting = () => say("collecting", [
  "Lorry's coming. Stand back…", "Here she comes. Mind the kerb…", "Beep, beep, beep. That's the lorry reversing…", "Lorry's here. Mind the bags…",
]);

export const collected = (b, count) => (b >= 10e9
  ? say("collectedBig", [`Payday! ${bytes(b)} on the lorry. It's in the Trash, so nothing's gone for good yet.`, `Proper haul: ${bytes(b)}. Lorry's groaning. Empty the Trash to get the space back.`])
  : say("collected", [`Lovely. ${things(count)}, ${bytes(b)}, off to the Trash. Changed your mind? Put it back.`, `That's ${bytes(b)} on the lorry. It's in the Trash, so you can still put it back.`, `Job done. ${cap(things(count))} hauled to the Trash. Nothing's gone for good yet.`]));

export const putBack = (count) => say("putBack", [
  `Put back where it was. ${cap(things(count))}, safe and sound.`, `Fished ${things(count)} out of the skip and put them back. No questions asked.`,
  "Ah. Sorry about that. All back where it was.", "Put back. Every bit where you left it.",
]);

export const poke = (hour) => say("poke", [
  "Oi! Watch the shell.", "Yes? I'm working.", "Ticklish, that.", "Careful. These claws are for rubbish.",
  "*snip snip* Just checking they still work.", "Need something binned?", "Mind the vest, it's freshly hi-vis'd.",
  "If you're a seagull, I'm not falling for it.", "Twenty years, never lost a bin. Lost a lid once. Don't ask.",
  "Mind the eye stalks.", "That tickles. Do it again and I'll bill you.", "Ow. That's my good claw.",
  "Yes, I'm real. As real as a crab in a vest gets.", "Poke the bins, not me.", "I'm not a button. Well. I suppose I am.",
  "Hello. Yes, still here. Where else would I be?",
  hour >= 23 || hour < 5 ? "It's gone midnight. Even I'm off the clock, nearly." : "Have you tried ticking something?",
]);

export const pokedTooMuch = () => say("pokedTooMuch", [
  "Right, that's it. One more and YOU'RE going in the recycling.", "Poke me again and I'm filing a complaint with the council.",
  "I've got a union, you know.", "That's it. I'm telling head office.", "I'll be putting this in my report.",
]);

export const seagull = () => say("seagull", [
  "Now look what you've done. He'll be up there all day.", "Brilliant. A seagull. On my head. Twenty years I've kept them off.",
  "Don't. Move. They can smell fear. And chips.",
]);
export const seagullLeaves = () => say("seagullLeaves", ["And stay off.", "Good riddance. Nicked a crumb, probably.", "He'll be back. They always are."]);

export const asleep = () => say("asleep", [
  "Zzz… (poke me if you need something)", "Zzz… just resting me eyes…", "Zzz… lovely bit of… bin…",
  "Zzz… twenty years… never missed a Thursday…", "Zzz… not the seagulls… zzz…",
]);
export const wake = () => say("wake", [
  "Wha—! I'm up. Just resting me eyes.", "Not asleep. Inspecting the floor.", "Mm? Yes. Rubbish. Where?",
  "Up! Up. Where were we?", "Hm? Just counting bins. Got to ten.",
]);

// Demo-only.
export const scrolled = () => say("scrolled", [
  "The small print's down there. It's all true, mind.", "Go on, have a read. I'll mind the bins.",
]);
export const downloaded = () => say("downloaded", [
  "Lovely! See you on the round.", "Right then. I'll get my vest on.", "New street! I'll learn where everything is. Won't take long.",
]);
export const shared = () => say("shared", ["Lovely. See you on the Mac, then.", "Sent. I'll be waiting by the bins."]);

// Demo-only: the one clue to Bin Run, said once, on the tenth poke.
export const runClue = "Bored? Between you and me: type run. On a phone, flick me up twice.";
