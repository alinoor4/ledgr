import 'package:flutter/material.dart';

import 'app_colors.dart';

/// How each seeded category looks, keyed by the text stored in `categories.icon`. A const map,
/// because an IconData built from a stored number breaks the release build's icon tree-shaking.
/// Flat disc, one glyph (Assignment 2's style, not MyMoney's badges).
const categoryStyles = <String, ({IconData icon, Color color})>{
  'restaurant': (icon: Icons.restaurant, color: Color(0xFFE57373)),
  'directions_car': (icon: Icons.directions_car, color: Color(0xFF9575CD)),
  'receipt_long': (icon: Icons.receipt_long, color: Color(0xFF757575)),
  'shopping_bag': (icon: Icons.shopping_bag, color: Color(0xFFFFB74D)),
  'smartphone': (icon: Icons.smartphone, color: Color(0xFF64B5F6)),
  'swap_horiz': (icon: Icons.swap_horiz, color: Color(0xFF4DB6AC)),
  'work': (icon: Icons.work, color: AppColors.income),
  'category': (icon: Icons.category, color: Color(0xFF9E9E9E)),
  // More for the categories a user adds. The picker offers all of them.
  'home': (icon: Icons.home, color: Color(0xFFA1887F)),
  'local_hospital': (icon: Icons.local_hospital, color: Color(0xFFF06292)),
  'school': (icon: Icons.school, color: Color(0xFF7986CB)),
  'flight': (icon: Icons.flight, color: Color(0xFF4FC3F7)),
  'local_grocery_store': (icon: Icons.local_grocery_store, color: Color(0xFFAED581)),
  'movie': (icon: Icons.movie, color: Color(0xFFBA68C8)),
  'local_gas_station': (icon: Icons.local_gas_station, color: Color(0xFFFF8A65)),
  'card_giftcard': (icon: Icons.card_giftcard, color: Color(0xFFFFD54F)),
  'savings': (icon: Icons.savings, color: Color(0xFF4DD0E1)),
  'fitness_center': (icon: Icons.fitness_center, color: Color(0xFFDCE775)),
  'pets': (icon: Icons.pets, color: Color(0xFF90A4AE)),
  'bolt': (icon: Icons.bolt, color: Color(0xFFFFE082)),
};

/// Wallet tile colour per provider key (`wallets.provider`); M2 adds JazzCash and the rest.
const walletColors = <String, Color>{'cash': Color(0xFF66BB6A)};
const walletColorFallback = Color(0xFF90A4AE);

/// What a wallet can wear, keyed by the text stored in `wallets.icon` (a const map for the same reason as
/// categoryStyles). MyMoney offers cash, card, piggy bank, Mastercard and VISA; these are Material glyphs, and
/// the same flat tile as the rest of LEDGR.
const walletStyles = <String, ({IconData icon, Color color})>{
  'account_balance_wallet': (icon: Icons.account_balance_wallet, color: Color(0xFF90A4AE)),
  'payments': (icon: Icons.payments, color: Color(0xFF66BB6A)),
  'credit_card': (icon: Icons.credit_card, color: Color(0xFF64B5F6)),
  'savings': (icon: Icons.savings, color: Color(0xFFF48FB1)),
  'account_balance': (icon: Icons.account_balance, color: Color(0xFF9575CD)),
  'smartphone': (icon: Icons.smartphone, color: Color(0xFFFFB74D)),
  'trending_up': (icon: Icons.trending_up, color: Color(0xFF4DB6AC)),
};
