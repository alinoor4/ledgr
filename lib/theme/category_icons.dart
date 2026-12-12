import 'package:flutter/material.dart';

/// How each category looks, keyed by the text stored in `categories.icon`. A const map, because an IconData built from
/// a stored number breaks the release build's icon tree-shaking. One colour per glyph: `IconBadge` draws it as a pastel
/// disc in light and a ring in dark. Every colour keeps 3:1 against the dark card, so no very dark hues.
const categoryStyles = <String, ({IconData icon, Color color})>{
  'restaurant': (icon: Icons.restaurant, color: Color(0xFFEF5D6B)),
  'directions_car': (icon: Icons.directions_car, color: Color(0xFF8B6CF0)),
  'receipt_long': (icon: Icons.receipt_long, color: Color(0xFF64748B)),
  'shopping_bag': (icon: Icons.shopping_bag, color: Color(0xFFF59E0B)),
  'smartphone': (icon: Icons.smartphone, color: Color(0xFF3B82F6)),
  'swap_horiz': (icon: Icons.swap_horiz, color: Color(0xFF14B8A6)),
  'work': (icon: Icons.work, color: Color(0xFF22A06B)),
  'category': (icon: Icons.category, color: Color(0xFF94A3B8)),
  // More for the categories a user adds. The picker offers all of them.
  'home': (icon: Icons.home, color: Color(0xFFB7791F)),
  'local_hospital': (icon: Icons.local_hospital, color: Color(0xFFEC4899)),
  'school': (icon: Icons.school, color: Color(0xFF6366F1)),
  'flight': (icon: Icons.flight, color: Color(0xFF0EA5E9)),
  'local_grocery_store': (icon: Icons.local_grocery_store, color: Color(0xFF65A30D)),
  'movie': (icon: Icons.movie, color: Color(0xFFA855F7)),
  'local_gas_station': (icon: Icons.local_gas_station, color: Color(0xFFF97316)),
  'card_giftcard': (icon: Icons.card_giftcard, color: Color(0xFFE11D48)),
  'savings': (icon: Icons.savings, color: Color(0xFF06B6D4)),
  'fitness_center': (icon: Icons.fitness_center, color: Color(0xFF84CC16)),
  'pets': (icon: Icons.pets, color: Color(0xFFA16207)),
  'bolt': (icon: Icons.bolt, color: Color(0xFFEAB308)),
  'local_cafe': (icon: Icons.local_cafe, color: Color(0xFFD97706)),
  'fastfood': (icon: Icons.fastfood, color: Color(0xFFF43F5E)),
  'directions_bus': (icon: Icons.directions_bus, color: Color(0xFF7C3AED)),
  'local_taxi': (icon: Icons.local_taxi, color: Color(0xFFCA8A04)),
  'two_wheeler': (icon: Icons.two_wheeler, color: Color(0xFF9333EA)),
  'wifi': (icon: Icons.wifi, color: Color(0xFF0284C7)),
  'water_drop': (icon: Icons.water_drop, color: Color(0xFF0891B2)),
  'checkroom': (icon: Icons.checkroom, color: Color(0xFFDB2777)),
  'child_care': (icon: Icons.child_care, color: Color(0xFFF472B6)),
  'sports_esports': (icon: Icons.sports_esports, color: Color(0xFF8B5CF6)),
  'music_note': (icon: Icons.music_note, color: Color(0xFFC026D3)),
  'menu_book': (icon: Icons.menu_book, color: Color(0xFF2563EB)),
  'spa': (icon: Icons.spa, color: Color(0xFF10B981)),
  'volunteer_activism': (icon: Icons.volunteer_activism, color: Color(0xFFBE185D)),
  'local_pharmacy': (icon: Icons.local_pharmacy, color: Color(0xFFDC2626)),
  'build': (icon: Icons.build, color: Color(0xFF78716C)),
  // Income's (incomeIcons)
  'storefront': (icon: Icons.storefront, color: Color(0xFF0D9488)),
  'laptop_mac': (icon: Icons.laptop_mac, color: Color(0xFF4F46E5)),
  'replay': (icon: Icons.replay, color: Color(0xFF0EA5E9)),
  'apartment': (icon: Icons.apartment, color: Color(0xFFB45309)),
  'trending_up': (icon: Icons.trending_up, color: Color(0xFF16A34A)),
  'sell': (icon: Icons.sell, color: Color(0xFFDB2777)),
  'emoji_events': (icon: Icons.emoji_events, color: Color(0xFFEAB308)),
};

/// The icons the category form offers an income category; an expense one gets the rest. The ones in [sharedIcons]
/// suit both.
const incomeIcons = {'work', 'storefront', 'laptop_mac', 'replay', 'apartment', 'trending_up', 'sell', 'emoji_events'};
const sharedIcons = {'card_giftcard', 'savings', 'category'};

/// Wallet tile colour per provider key (`wallets.provider`); M2 adds JazzCash and the rest.
const walletColors = <String, Color>{'cash': Color(0xFF22A06B)};
const walletColorFallback = Color(0xFF64748B);

/// What a wallet can wear, keyed by the text stored in `wallets.icon` (a const map for the same reason as
/// categoryStyles): Material glyphs on the same tile as the rest of LEDGR.
const walletStyles = <String, ({IconData icon, Color color})>{
  'account_balance_wallet': (icon: Icons.account_balance_wallet, color: Color(0xFF64748B)),
  'payments': (icon: Icons.payments, color: Color(0xFF22A06B)),
  'credit_card': (icon: Icons.credit_card, color: Color(0xFF3B82F6)),
  'savings': (icon: Icons.savings, color: Color(0xFFEC4899)),
  'account_balance': (icon: Icons.account_balance, color: Color(0xFF8B6CF0)),
  'smartphone': (icon: Icons.smartphone, color: Color(0xFFF59E0B)),
  'trending_up': (icon: Icons.trending_up, color: Color(0xFF14B8A6)),
};

/// The kinds of wallet, keyed by the text stored in `wallets.type`, in the form's order: each with its name and the
/// icon (a walletStyles key) the form picks with it.
const walletTypes = <String, ({String label, String icon})>{
  'bank': (label: 'Bank', icon: 'account_balance'),
  'mobile': (label: 'Mobile wallet', icon: 'smartphone'),
  'cash': (label: 'Cash', icon: 'payments'),
  'card': (label: 'Credit card', icon: 'credit_card'),
  'savings': (label: 'Savings', icon: 'savings'),
  'investment': (label: 'Investment', icon: 'trending_up'),
};
