# Groups and invitations

Scope: group membership, the invite link, and sharing a wishlist into a group.
Read before touching `lib/features/group/` or the `/join` route. Paths are
relative to `lib/features/group/`, then to the repository root.

## Responsibility

- Create, rename, join, and leave groups.
- Group membership.
- Invitation links.
- Sharing and un-sharing wishlists into a group.

## Layout

The area is split into `domain/`, `data/`, `application/` and
`presentation/`. List the current files with
`find lib/features/group -name '*.dart' | sort`.

## Key types

- `Group` — `id`, `name`, `ownerId`, `members: List<String>` (uids); collection `groups`.
- `GroupRepository extends FirebaseRepository<Group>` — `joinGroup(groupId, userId)`
  (`FieldValue.arrayUnion`) and `leaveGroup(groupId, userId)` (`FieldValue.arrayRemove`),
  plus `listForMember(userId)` / `listOwnedBy(ownerId)` (one-shot queries for callers
  that cannot wait on a stream) and `transferOwnership(groupId, newOwnerId,
  remainingMembers)` (one atomic update of `ownerId` and `members`).
- Use cases: `CreateGroupUseCase` (owner is also the first member),
  `JoinGroupUseCase`, `LeaveGroupUseCase`, `UpdateGroupUseCase` (rename),
  `ShareWishlistWithGroupUseCase`.
- `GroupDetailsPage.getInvitationLink(groupId, {String? origin})` builds the invite URL.
- `JoinGroupPage` handles the invite deep link.
- `GroupDetailsPage` reads through providers in `presentation/providers/group_details_providers.dart`:
  `groupProvider(id)` (group document), `groupSharedWishlistsProvider(id)` (wishlists shared with
  the group), `groupMembersProvider(id)` (member users, resolved from the group), and
  `wishlistOwnerProvider(ownerId)` (one owner profile, cached per uid). All are family-keyed,
  auto-dispose reads. `myWishlistsProvider` is the signed-in user's wishlists for the share
  dialog and stays empty without a session.

## Invariants

- Membership is intentionally uncapped: any signed-in user holding the group id joins themselves,
  and groups are expected to stay small. The member list reads every member profile in batches of
  at most 30 ids (`whereIn`'s Firestore limit) and combines the batch streams.
- Membership changes are single field updates on the group document, so two concurrent joins cannot
  overwrite each other and there is no second collection to keep in sync.
- Account deletion calls `transferOwnership`, which changes `ownerId` and `members` in one update;
  the group is deleted instead only when no member remains.
- `CreateGroupUseCase` writes the creator into `members` in the same document as `ownerId`, so the
  two cannot disagree.
- `GroupDetailsPage` gates the edit and copy-invite actions on `isOwner`; everyone else gets Leave.
  Without a signed-in uid it drops the owner actions, Leave and the Share button; the section's
  add control still opens the share dialog, which makes no query and lists nothing. The edit
  action uses `goNamed` so the edit path is the browser address; the edit page loads the group by
  path id through `EntityEditLoader` and `groupProvider`, so a reload or direct URL opens the
  editor, and missing or unreadable groups show `EntityNotFoundPage`. Opening the edit URL
  directly renders the form for a signed-in reader, while the rules deny a non-owner rename.
- `ShareWishlistWithGroupUseCase` rewrites the wishlist's `sharedWithGroups` with the group id
  added only when absent, which is what makes a repeated share harmless.
- The group's "Shared Wishlists" list is the set of wishlists whose `sharedWithGroups`
  `arrayContains` the group id; a wishlist is removed by its owner. Each row renders inside a
  `BrandCard` at the page's row margin. `GroupWishlistRow` shows the viewer's own wishlist
  without waiting on an owner read, shows loading for another owner until the profile
  resolves, and falls back to the unknown-owner label when the resolved owner has no display
  name (including a blank one) or the profile read fails.
- At a phone width, the Leave Group tap target does not intersect the Share Wishlist button.
  Only the owner's member row is labelled Owner, and a long unbroken member name truncates
  with an ellipsis before that label.
- The invite format is `<origin>/join?group=<groupId>` — a real path, not a hash URL. Web
  uses the current origin; native uses `https://wishtogether.gift`. On iOS the URL is a
  Universal Link (`app_links`); the router receives the location `/join?group=<groupId>` and
  preserves it as `redirect_to` through login, verification, and profile, so an invited,
  not-yet-onboarded user still lands on the join page. Legacy hash links are not
  supported (`docs/deep-links.md`).
- Accepting an invite for a group the viewer already belongs to goes straight to that
  group's details page. The navigation is reported as a replacement, so on web the invite
  entry is replaced rather than stacked and Back does not return to `/join`. There is no
  "already a member" page; the group fetch, not the home list, decides membership.
- The join route is keyed by its path, not its query string, so a second invite link in the
  same session updates the page in place. The page re-reads the group when `groupId`
  changes, so the name and the membership decision always describe the link just followed.
  A rebuild that keeps the same group id does not re-read; leaving the page and returning,
  or reloading, reads again. Distinguishing a failed read from a missing group, and
  offering a retry, is a separate change.

## Data flow

`HomePage` streams the user's groups with `streamWhere('members', arrayContains: uid)`.
`GroupDetailsPage` watches `groupProvider` for the document, `groupMembersProvider` for the
member users, and `groupSharedWishlistsProvider` for the shared wishlists; each row watches
`wishlistOwnerProvider(wishlist.ownerId)` for its owner line, so the page never calls a
repository in `build`. The page imports no `service_locator.dart`; commands (remove, share,
leave) go through the bridge providers. Joining uses the current uid from `AuthSession`; no uid
is passed in from the UI.

## How it is tested

Tests live under `test/features/group/<layer>/`; the invite-link redirect matrix lives in
`test/core/router_test.dart`. List the current files with
`find test/features/group -name '*_test.dart' | sort`; each file is named for the unit under
test, and each test for the behaviour it pins.
