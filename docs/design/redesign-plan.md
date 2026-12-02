# Access Map redesign plan (2026-12-02)

Status: proposal, waiting for the Director's approval of the mockup
(`docs/design/mockup.html`).

## Research sources
- Wheelmap.org, opened in a browser at phone width: onboarding legend, map pins,
  place card.
- App Store listings and reviews: Wheelmap, AccessNow, AXS Map, Sociability, Roll
  Mobility. The Google blog on Accessible Places (2020). BGR (Oct 2026).
- W3C WCAG 2.2: 1.4.3 Contrast, 1.4.11 Non-text contrast, 2.5.8 Target size.
- Not opened (JS-only or blocked): Apple HIG, Material 3 docs, Google Play, Reddit.
  Review samples are small (3 to 123 ratings), so treat them as anecdotes.

## What others do, and what we do

| Reference | What it does | What we take |
|---|---|---|
| Wheelmap | Traffic-light status. Each status has its own shape (circle, hexagon, square, diamond). The icon inside a pin shows the place type. | Shape plus icon plus colour for every status. Never colour alone. |
| Wheelmap place card | Bottom sheet with a close button, a tinted status row, "Nearest WC 39 yd", "Open in Maps app", "Report a problem". | The same actions. Nearest accessible toilet and directions handoff. |
| Google Maps | Marks accessible entrances. Shows "confirmed no accessible entrance" as its own state. Accessibility must be switched on in settings. | Unknown, verified-yes and verified-no are distinct states. Accessibility is on by default. |
| Roll Mobility | Short yes/no questions build a rating. Points and ranks for volunteers. Reviewers complained there is no "unknown" answer, small targets and a laggy UI. | Every question has "Not sure". Targets are 48 dp, 56 dp for main actions. Light volunteer stats only. |
| AccessNow | Quick rate in seconds, or a full review. Reviewers complained about wrong "fully accessible" labels and places that closed long ago. | Measured values beside every score. "Checked 3 days ago" freshness. "Report a problem / closed". |
| Sociability | VoiceOver, larger text and differentiate-without-colour support, praised by disabled users. | Dynamic type up to 200%, a Semantics label on every pin, Reduce Motion respected. |
| Rollin | 0-100 score from weighted features, with a verified flag. | Already ours. We add "needs 2 more people" and "verified by 5". |

## Features (in order)
1. **My needs.** Chosen at first launch and changeable in Me: wheelchair, walking
   aid, stroller, low vision. The map filters and words the status for that need,
   e.g. "Accessible for wheelchair users". It reuses the ontology's features, with
   no new scoring.
2. **Search** by name and type (clinic, pharmacy...). Works without location.
3. **Place card**: score ring, a sentence about the need, a facts grid with
   measured values, "verified by N · checked X ago", photos, and the actions
   Directions, Report, Share, Report a problem.
4. **List tab**: nearby places by distance, with the same status chips. This is
   the screen-reader-first view.
5. **Report wizard**: one question per screen, 5 steps or fewer, big answer cards
   with pictures, "Not sure" always available, measuring optional (a stepper),
   photos at the end, the draft kept on back.
6. **Me tab**: my needs, text size, my reports with their states, volunteer
   count, moderator entry (only after a moderator signs in, through a link at the
   bottom).
7. **Onboarding**: 2 cards. What the shapes mean, then pick your needs.

Deferred: offline cache, notifications, Armenian/Russian translation (the layout
is ready for longer words; a native speaker must write the copy).

## Design tokens

Colors. All ratios were computed with the WCAG formula; text needs 4.5:1, icons and
pins need 3:1.

| Token | Light | Dark |
|---|---|---|
| background | #F4F6F9 | #12161C |
| surface | #FFFFFF | #1C222B |
| ink | #14181F (17.8) | #E8ECF2 (15.3) |
| ink-muted | #4A5260 (7.9) | #A3ABB8 (7.8) |
| primary (buttons, links) | #2F5BD3 (5.9) | #8FB0FF (8.5) |
| accessible | #1B7A4B, circle + ♿ (5.3) | #5BCB8E (9.0) |
| partial | fill #F2B84B, ink #14181F; text #8A5A00 (5.9), rounded square + half | #F2B84B (10.1) |
| not accessible | #B23A1F, octagon + bar (6.0) | #FF8A73 (7.9) |
| not checked | #5F6773, dashed ring + ? (5.7) | #A3ABB8 (7.8) |

Type: the system font, scaling with the OS setting. Title 28/34 600, place name
22/28 600, body 17/24, label 15/20 500, caption 13/18.
Radii: 12 for fields and chips, 20 for cards, 28 for the sheet, full for pills.
Elevation: 3 levels only.
Motion: 200-300 ms ease-out. The score ring fills once. Everything becomes a fade
under Reduce Motion.
Map: tiles muted to low saturation so the pins are the only strong colour.
