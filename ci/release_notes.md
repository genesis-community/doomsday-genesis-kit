<!--- Release Notes for v1.1.2 -- Do not move --->
## Doomsday kit 1.1.2

This release moves the kit to Doomsday 0.9.9, which is a maintenance update of the server.

### Breaking changes

There are none. You don't need to change any environment file or parameter to take this release. Redeploy to run the new server.

### Genesis minimum

This kit needs Genesis 3.1.0 or later, the same as 1.1.1.

### BOSH releases the kit pins

The kit pins one release, doomsday 0.9.9, up from 0.9.8. It does not pin the stemcell version, so it uses the latest stemcell of the configured OS unless you set `stemcell_version`.

### Changes

Doomsday 0.9.9 is built with Go 1.27.5 and updates its Go modules, including golang.org/x/crypto 0.62.0 and golang.org/x/net 0.65.0.

Cron notification schedules now accept a `CRON_TZ=` prefix that sets the time zone. Existing schedules fire at the same times as before.

The kit's documentation now links to the Doomsday BOSH release in the cloudfoundry-community organization, where it is maintained.
