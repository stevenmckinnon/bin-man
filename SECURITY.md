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
- Head office runs your own `claude` command, only if it's signed by Anthropic (on macOS 14.4 and later the kernel refuses anything else; before that it's checked as it starts, which is weaker), with its built-in tools switched off and only Bin Man's read-only tools; it can only propose.
- Those tools are answered inside the running app, and only for the `claude` it started for that chat turn. From 0.16.0, another program on your Mac can't start Bin Man as a tool server, or connect to the app's, to look around with Bin Man's access. Copies from before 0.16.0 still can be started that way, and a program that keeps or downloads one gets the access you've given Bin Man, because macOS ties that access to who signed the app, not to which version it is. Nothing in a newer version can change that. (The `claude` that Bin Man starts still runs with the access you've given Bin Man, as before.)
- Releases are signed with a Developer ID and notarized by Apple. Updates are EdDSA-signed, and the app refuses any update whose signature doesn't match the key built into it.

[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) lists every piece of code that can move or delete a file.
