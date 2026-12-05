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
};

/// Wallet tile colour per provider key (`wallets.provider`); M2 adds JazzCash and the rest.
const walletColors = <String, Color>{'cash': Color(0xFF66BB6A)};
const walletColorFallback = Color(0xFF90A4AE);
