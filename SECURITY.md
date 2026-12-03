# Security and safety

Bin Man moves files to the Trash and, when you ask, empties it. A bug that makes it offer, move or delete the wrong thing is a safety problem, and is treated like a security one.

## Reporting a problem

Report it privately through GitHub: [Report a vulnerability](https://github.com/stevenmckinnon/bin-man/security/advisories/new) (the repository's Security tab). Please don't open a public issue for it.

Report it this way if Bin Man:

- suggested, put on the kerb, collected or deleted something it shouldn't have (anything outside your home folder, inside a private place listed in [PRIVACY.md](PRIVACY.md), on your keep list, or that it called safe when it wasn't);
- followed a link, alias or a trick in a file name out of where it was looking;
- put something back over a file that had appeared there since;
- let head office (Claude) do more than read names, sizes and dates and propose a card;
- accepted an update that wasn't properly signed, or could be made to;
- sent anything off your Mac that PRIVACY.md says it doesn't.

Say which version (Bin Man › About Bin Man), what you did, what happened, and how to make it happen again if you can. **Please don't attach real file listings or screenshots that show private names or paths**; describe the shape of the folder instead, or make a small throwaway one that shows it.

This is a one-person open-source project, so replies are best-effort, but every report is read.

## If something went missing

Everything Bin Man collects goes to the Trash first. Until you empty it:

1. Open Bin Man and press **Put it back** in the bottom bar, or open **Hauls** and choose the collection. Each item goes back to where it was (never over anything that's appeared there since).
2. Or open the Trash in Finder, select the items and choose File › Put Back.

Emptying the Trash (in Finder, or the separately confirmed "Empty Trash" on Bin Man's Trash bin) is the only permanent deletion.

## How it's kept safe

- One place in the code decides what may be listed, proposed or binned (`PathPolicy`): your home folder only, never a long list of private places, never your keep list, never through a link.
- Every item is checked again right before it's moved, and anything whose path now leads somewhere else is refused.
- Head office runs your own `claude` command, only if it's signed by Anthropic, with its built-in tools switched off and only Bin Man's read-only tools; it can only propose.
- From 0.16.0, where macOS allows it, `claude` runs on its own: macOS counts it as itself, not as Bin Man, so it holds none of the access you've given Bin Man. For Full Disk Access this was tested on macOS 27.2 only, from a build that has it: a program started as Bin Man could open a place only Full Disk Access reaches, and one started on its own was kept out.
- `claude` is started paused and checked while it's stopped: Anthropic's signature, and exactly the arguments Bin Man gave it. Where macOS lets Bin Man tell, it must also not have run anything before the check. If any of that fails, it's killed, with anything it started. On macOS 14.4 and later this means giving up the kernel's own refusal of anything but Anthropic's `claude`, because the two can't be combined, not with public API. It's given up only in exchange for `claude` holding none of Bin Man's access, and Bin Man's own checks stay.
- The way macOS offers to do this isn't documented. The old way, with Bin Man's access (and on macOS 14.4 and later only if the kernel agrees it's Anthropic's), remains only as a fallback: where macOS doesn't have the call, turns it down, or can't confirm it took. A start that simply fails is reported as an error, never tried again the old way. Settings › Head office says which way it went. Copies of Bin Man from before 0.16.0 start `claude` with their access, as they always did.
- Those tools are answered inside the running app, and only for the `claude` it started for that chat turn. From 0.16.0, another program on your Mac can't start Bin Man as a tool server, or connect to the app's, to look around with Bin Man's access. Copies from before 0.16.0 still can be started that way, and a program that keeps or downloads one gets the access you've given Bin Man, because macOS ties that access to who signed the app, not to which version it is. Nothing in a newer version can change that. A program that controls your genuine `claude`'s own configuration still controls what it asks head office's read-only tools, within the same limits as any chat turn, but, where `claude` runs on its own, no longer gets Bin Man's access through it.
- Releases are signed with a Developer ID and notarized by Apple. Updates are EdDSA-signed, and the app refuses any update whose signature doesn't match the key built into it.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) lists every piece of code that can move or delete a file.
