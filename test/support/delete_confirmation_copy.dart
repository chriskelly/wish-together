/// The delete-confirmation sentence for an object named [name].
///
/// Kept separate from the production formatter so tests pin the literal copy.
String namedDeleteCopy(String name) =>
    'Are you sure you want to permanently delete "$name"?';
