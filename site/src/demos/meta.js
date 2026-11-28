// What the page needs to know about each demo before any of its code loads: the stage's two design sizes (so the
// static poster reserves the exact box the live stage will fill), the poster files, and what it shows, for screen
// readers. Used by the prerendered page (Home.jsx), the island loader (main.jsx) and scripts/posters.js.
// Keep `wide`, `compact` and `below` in step with each demo's <Stage>.
export const DEMO_META = {
  collect: {
    wide: [1072, 676], compact: [358, 372], below: 640,
    label: "Animated demo of Bin Man's window. Three folders in the Xcode bin are ticked, and a bag appears on the kerb on the pixel street for each one while the total on the kerb rolls up to 7.91 GB. Collect now is pressed and confirmed, the lorry drives along the street and takes the bags, the folders leave the list, and the bar says 7.91 GB was hauled to the Trash. Then Put it back is pressed and the folders return.",
    caption: "Tick what can go, collect it, and change your mind if you like: it all comes back from the Trash.",
  },
  office: {
    wide: [1072, 680], compact: [358, 520], below: 640,
    label: "Animated demo of the head office chat pane. Someone asks what's eating their disk. Bin Man shows three checks as he makes them, each with a tick, then answers, and a proposal card called Old project rubble opens with four build folders and their sizes. One is unticked, Put on the kerb is pressed, and the card settles to say three things are out on the kerb, 7.91 GB.",
    caption: "Head office looks around, suggests a cleanup as a card, and you untick what you'd rather keep.",
  },
  binday: {
    wide: [550, 364], compact: [358, 290], below: 520,
    label: "Animated demo of bin day on a Mac desktop. The evening before, a notification from Bin Man arrives: Bin day tomorrow at 9:00, three things, 7.91 GB on the kerb, last call for anything else. Then Bin Man's menu bar glance opens, showing free space, what's on the kerb, the next bin day, memory pressure (normal) and a Collect now button.",
    caption: "The evening before bin day he reminds you, and the menu bar always shows what's out.",
  },
  keep: {
    wide: [560, 344], compact: [358, 316], below: 560,
    label: "Animated close-up of Bin Man's Big files bin. Keep this is pressed on a file called Taxes 2019.zip; the row leaves, the rows below close up, and the bar at the bottom says Keeping Taxes 2019.zip, with Undo. Undo is pressed and the row comes back.",
    caption: "Keep this, and he stops suggesting it. Undo is right there if you didn't mean it.",
  },
  memory: {
    wide: [580, 516], compact: [358, 372], below: 580,
    label: "Animated demo of Bin Man's Memory panel. The memory gauge in the window's toolbar turns from Memory to Memory tight, and Bin Man says on his street that memory's getting tight. The gauge is clicked and the Memory panel opens: memory pressure Tight, a bar showing where the memory is, and the open apps biggest first. Paintbox, with 9 helpers, open 4 days and holding 6.42 GB, carries his note: been open 4 days, quitting and reopening often shrinks it. Quit is pressed on Paintbox; it closes, the rows below move up, app memory shrinks in the bar, the gauge goes back to Memory, and he says Paintbox's gone home. Then Back to the bins closes the panel.",
    caption: "When memory's tight he shows you who's using it, and you decide what to quit. There's no \"free up RAM\" button.",
  },
  uninstall: {
    wide: [600, 680], compact: [358, 500], below: 600,
    label: "Animated demo of uninstalling an app with Bin Man. An app called Paintbox is dragged from a Finder window of Applications onto Bin Man's street, which lights up. A card opens: his line says that's Paintbox and its crumbs, 1.3 GB, and its data, 5.5 GB, stays unless you say. Its caches, preferences and saved state are ticked; its data, under its own heading, is unticked, and the switch Also remove its data is off. Put it on the kerb is pressed: a wooden crate appears at the left end of the pavement and the kerb bar says Uninstall Paintbox, 1.3 GB. Collect now is pressed and confirmed, the lorry stops at the crate and takes it, Paintbox leaves the Applications window, and he says its data, 5.5 GB, is still in your Library. Then Put it back is pressed and Paintbox returns to Applications.",
    caption: "Drop an app on him: it goes with its leftovers, its data stays unless you say, and Put it back fetches the lot out of the Trash.",
  },
};
