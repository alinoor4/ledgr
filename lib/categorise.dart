/// Seeded keywords: what a counterparty's name contains → the category it belongs to.
const _keywords = <String, String>{
  'foodpanda': 'Food',
  'careem': 'Transport',
  'indrive': 'Transport',
  'bykea': 'Transport',
  'k-electric': 'Bills',
  'sngpl': 'Bills',
  'ptcl': 'Bills',
  'daraz': 'Shopping',
};

/// The category name for a payment. The user's own choices ([merchantMap], lowercase merchant →
/// category name) win, then the keywords; otherwise money in is Income and money out is Other.
String categoryName(String direction, String? counterparty, Map<String, String> merchantMap) {
  final who = (counterparty ?? '').toLowerCase();
  final own = merchantMap[who];
  if (own != null) return own;
  for (final e in _keywords.entries) {
    if (who.contains(e.key)) return e.value;
  }
  return direction == 'credit' ? 'Miscellaneous' : 'Other';
}
