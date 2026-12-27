# Prompt: port a DBeaver setup into dbDB

Give this to a coding agent on the owner's Mac. It copies the owner's Oracle connections out of DBeaver into dbDB's
settings. Connection *details* are plain JSON and safe to read; passwords are another matter — see the hard rules.

## What dbDB needs (the target)
- One file, `~/external/dbdatabase/settings.toml` (the folder keeps the old `dbdatabase` name on purpose). dbDB reads
  Oracle via `tnsnames.ora`, not host/port, so every connection is one `[[connection]]` block:
  ```toml
  [[connection]]
  tns    = "DEVDB"       # an alias that exists in the tnsnames.ora dbDB uses, OR host:1521/service
  name   = "DEV"         # unique; dbDB refuses two with the same name
  user   = "app_read"
  schema = "SCHEMA_A"    # optional; the default schema
  color  = "blue"        # one of blue, yellow, purple, green, red; leave the owner's existing ones as they are
  read_only = true       # optional
  ```
- Passwords are NOT in this file. dbDB keeps each one in the login Keychain: service `com.dbdatabase.oracle`,
  account `<name>:<user>` (exactly the connection `name`, a colon, the `user`). dbDB also just asks for the password
  on first connect and offers to save it — that is the normal path, and the safe default here.
- dbDB has a connection editor (the `+` in the sidebar, or ⌃K on a connection). Adding or editing there writes this
  same file, so a human doing it by hand is always an option; prefer it when anything is unclear.

## Where DBeaver keeps it (the source, read-only)
- `~/Library/DBeaverData/workspace6/<project>/.dbeaver/data-sources.json` — connection details, plain JSON. For each
  Oracle entry under `connections` (`provider` is `oracle`): `name`, `configuration.user`, and under
  `configuration.provider-properties` the keys `@dbeaver-connection-type@` (TNS or host), `@dbeaver-tns-path@`
  (folder of its tnsnames.ora), and for TNS the alias; for host type, `configuration.host/port/database(service)`.
  `read-only` and the default schema may be there too. Folders group connections; ignore non-oracle providers.
- `.../.dbeaver/credentials-config.json` — the saved passwords, ENCRYPTED. It exists only when DBeaver's master
  password is OFF; with it on, there is no readable password anywhere.

## Do this
1. Read `data-sources.json` from every workspace/project. List each Oracle connection you find: name, user, whether
   it is TNS (with alias + tns path) or host-based (host/port/service), read-only, schema. Show the owner this list
   and what each will become; make nothing up.
2. Map to `[[connection]]`:
   - TNS alias -> `tns = "<alias>"`. Note the connection's `@dbeaver-tns-path@`: if several differ, tell the owner,
     because dbDB uses ONE tnsnames.ora (its `tns_admin`, else DBeaver's). An alias dbDB can't resolve won't connect.
   - Host-based -> `tns = "<host>:<port>/<service>"` (dbDB accepts that form).
   - Keep names unique; if DBeaver has duplicates, suffix or ask. Give new connections colours from the list above,
     not used yet; leave any the owner already has untouched.
3. Merge, don't clobber: if `settings.toml` already has connections, add only missing ones and show a diff first.
   Back the file up before writing. Keep the existing top settings (`tns_admin`, `schemas`, `rows`, `vim`, …).
4. Passwords: default to NOT copying them. Tell the owner dbDB will ask on first connect and offer to save to Keychain
   — one click, nothing to prepare. Only if the owner explicitly asks AND their DBeaver has no master password, you may
   OFFER to decrypt `credentials-config.json` (community scripts use AES-128-CBC, a published key, 16-byte IV prefix)
   and write each secret with:
   `security add-generic-password -U -s com.dbdatabase.oracle -a "<name>:<user>" -w` (let `security` prompt for the
   value; never put the password in a command line, a file, an env var, a log, or your own output).
5. Verify: start dbDB (`open -a dbDB`), or have the owner connect to one imported connection. Report what imported,
   what needs a tns alias or a password, and anything you skipped.

## Hard rules
- Connection details: read freely. Passwords/secrets: never print, log, paste, store in plaintext, or send anywhere.
- Never run DBeaver's or anyone's decryption on a master-password-protected store, and never try to find or break a
  master password. If the only readable path needs the owner's secret, stop and hand it back to them.
- Change nothing inside DBeaver. Treat its files as read-only.
- When unsure, write the connection block and let the owner type the password in dbDB. That is the whole point: details
  move automatically, secrets stay the owner's to re-enter.
