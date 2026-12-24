/// Returns the dock tab reached by a horizontal swipe.
///
/// A left swipe moves to the next tab and a right swipe moves to the previous
/// one. The result is clamped to the available dock destinations.
int mainTabIndexAfterHorizontalSwipe({
  required int currentIndex,
  required double horizontalDistance,
  double horizontalVelocity = 0,
  int tabCount = 4,
}) {
  if (tabCount <= 0) return 0;

  final current = currentIndex.clamp(0, tabCount - 1).toInt();
  final swipeLeft = horizontalDistance <= -60 || horizontalVelocity <= -350;
  final swipeRight = horizontalDistance >= 60 || horizontalVelocity >= 350;
  if (!swipeLeft && !swipeRight) return current;

  return (current + (swipeLeft ? 1 : -1)).clamp(0, tabCount - 1).toInt();
}


/// Whether two main destinations share the profile-style header geometry.
///
/// Games (1), Calls (2), and Me/Settings (3) use matching pinned-header
/// proportions, so transitions between them can use a header-anchored morph.
/// Chats (0) keeps its lighter tab transition.
bool usesSharedProfileHeaderMorph({
  required int fromIndex,
  required int toIndex,
}) {
  const firstProfileTab = 1;
  const lastProfileTab = 3;
  return fromIndex != toIndex &&
      fromIndex >= firstProfileTab &&
      fromIndex <= lastProfileTab &&
      toIndex >= firstProfileTab &&
      toIndex <= lastProfileTab;
}
