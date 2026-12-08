/// Which account's data the repositories should see. Set by [AuthService]
/// on sign-in and cleared on sign-out; nothing in the database layer reaches
/// into the auth layer itself, it just trusts whatever account id it's
/// handed.
///
/// One instance is shared by every repository that needs ownership
/// filtering (`ModuleRepository`, `NoteRepository`), via [Repositories].
class OwnerContext {
  String? ownerId;

  /// The signed-in owner, or null if nobody is.
  bool get hasOwner => ownerId != null;

  /// True for a record that belongs to the active owner. A null
  /// [recordOwnerId] is content written before accounts existed (or
  /// restored from an export, which carries no owner) - it's visible to
  /// whoever is signed in until something claims it (e.g.
  /// `AccountRepository.claimOrphanedContent`).
  bool isOwnedBy(String? recordOwnerId) =>
      recordOwnerId == null || recordOwnerId == ownerId;
}
