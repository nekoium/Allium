# Allium product rules

Allium is a temporary, local-first inbox. Preserve the quiet Material 3 Paper interface established in 0.1.0 through 0.1.2. Follow [the design and screenshot gates](docs/DESIGN.md#screenshot-acceptance) for every user-visible change.

- Put content first. Keep the Plum and Lilac palette, white 16-radius cards and existing typography and spacing. Use at most one primary action per group. No tutorial in the inbox, raw exception, private path or technical status dump.
- Display the actual state, not an optimistic preference. Never expose unverified bytes. Separate cancellation from deletion, ask before discarding progress, and distinguish Retry from Restart. Neither changes expiry.
- Images and shared-folder attachments are limited to 20 MiB each. Updated LAN / Tailscale peers have no fixed ordinary-file cap. Confirm above 20 MiB and respect peer capability and available storage.
- Before release compare real Windows and Android clients with the same-size baseline. Record the build, profile, dimensions, text scale, states, interactions, and any unverified items. Fixture data is welcome when identified; a mockup or widget rendering cannot replace client screenshots. Use isolated profiles and publish only reviewed, non-personal images with working links.
