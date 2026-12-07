import 'money.dart';

// Appendix C of the plan. Every pattern below was written against the layouts of real messages
// (digits and names hidden), never from memory. A provider with no templates sends its messages
// to the review queue until its messages have been exported and templates written.

class Template {
  Template(this.id, this.kind, String pattern) : re = RegExp(pattern, caseSensitive: false);
  final String id;
  final String kind; // 'debit' | 'credit' | 'ignore'
  final RegExp re; // named groups: amount (debit and credit), counterparty, fee and date (optional)
}

class Provider {
  Provider(this.key, this.name, this.senders, this.templates, {String? balance, String? ref, this.channel = 'sms'})
    : balance = balance == null ? null : RegExp(balance, caseSensitive: false),
      ref = ref == null ? null : RegExp(ref, caseSensitive: false);
  final String key; // stored in wallets.provider
  final String name; // the wallet's name
  final List<String> senders; // exact SMS addresses, as seen in an inbox (app package names for 'notif')
  final List<Template> templates; // tried in order
  final String channel; // 'sms' (read from the inbox) or 'notif' (drained from the listener's queue)
  final RegExp? balance; // named group: balance
  // Named group: ref, the bank's own id for a payment. A bank that sends one payment twice has one,
  // and importMessages stores a payment once per ref. shortcut: a message without it (the pattern
  // finds nothing) is keyed on its SMS id, so a repeat of it is stored twice; upgrade when one shows up.
  final RegExp? ref;
}

class Parsed {
  const Parsed(this.kind, this.amountMinor, {this.counterparty, this.balanceMinor, this.ref, this.at});
  final String kind; // 'debit' | 'credit' | 'ignore'
  final int amountMinor;
  final String? counterparty;
  final int? balanceMinor;
  final String? ref; // see Provider.ref
  final DateTime? at; // when the payment happened, where the message writes it: a receipt on screen may be an old one
}

/// null: no template matched (the message goes to review if it mentions an amount).
/// kind 'ignore': a promo or a failed payment, dropped.
Parsed? parse(Provider p, String body) {
  final text = body.replaceAll(RegExp(r'\s+'), ' ').trim();
  for (final t in p.templates) {
    final m = t.re.firstMatch(text);
    if (m == null) continue;
    if (t.kind == 'ignore') return const Parsed('ignore', 0);
    // Throws if the template has no `amount` group, so the corpus test catches it. The spaces: a screen shows the
    // paisa in a view of their own ("Rs. 1,250" ".50").
    final amount = parseMinor(m.namedGroup('amount')!.replaceAll(' ', ''));
    if (amount == null) continue;
    final at = m.groupNames.contains('date') ? _date(m.namedGroup('date')!) : null;
    if (m.groupNames.contains('date') && at == null) continue; // to review: today's date would make an old receipt new
    // A fee leaves the wallet too, so the debit is the principal plus the fee.
    final fee = m.groupNames.contains('fee') ? parseMinor(m.namedGroup('fee') ?? '') ?? 0 : 0;
    final bal = p.balance?.firstMatch(text)?.namedGroup('balance');
    return Parsed(
      t.kind,
      amount + fee,
      counterparty: m.groupNames.contains('counterparty') ? m.namedGroup('counterparty')?.trim() : null,
      balanceMinor: bal == null ? null : parseMinor(bal),
      ref: p.ref?.firstMatch(text)?.namedGroup('ref'),
      at: at,
    );
  }
  return null;
}

const _months = [
  'january', 'february', 'march', 'april', 'may', 'june', //
  'july', 'august', 'september', 'october', 'november', 'december',
];

/// "December 7,2026 at 19:47" (JazzCash's receipt) → that time on the phone's clock; null if it isn't one.
DateTime? _date(String s) {
  final m = RegExp(r'^([a-z]+) (\d{1,2}), ?(\d{4}) at (\d{1,2}):(\d{2})$', caseSensitive: false).firstMatch(s);
  final month = _months.indexOf(m?[1]!.toLowerCase() ?? '');
  if (m == null || month < 0) return null;
  return DateTime(int.parse(m[3]!), month + 1, int.parse(m[2]!), int.parse(m[4]!), int.parse(m[5]!));
}

// Every Meezan message opens with the amount ("PKR 1,250.00 sent to …"), so a template is the rest.
String _pkr(String rest) => r'^pkr (?<amount>[\d,]+(?:\.\d+)?) ' + rest;

/// Wallets LEDGR can read.
final providers = [
  Provider(
    'mashreq',
    'Mashreq NEO',
    ['8025'],
    [
      // Ignores first: a declined purchase says "purchase/cash withdrawal of PKR …", which the card template must not see.
      Template('mn.declined', 'ignore', r'debit card ending with \d+ has been declined'),
      Template('mn.otp', 'ignore', r'^the otp is \d+ for '), // a card OTP: the purchase comes in its own message
      Template(
        'mn.raast',
        'debit',
        r'pkr (?<amount>[\d,]+(?:\.\d+)?) with pkr (?<fee>[\d,]+(?:\.\d+)?) fee sent from \S+ to (?<counterparty>.+?) \*+\d+(?: .*?)? via raast',
      ),
      Template('mn.received', 'credit', r'^dear customer, pkr (?<amount>[\d,]+(?:\.\d+)?) was received in '),
      // PKR only: a USD purchase has no rupee figure, so it must stay unmatched and go to review.
      Template(
        'mn.card',
        'debit',
        r'debit card ending \d+ for pkr (?<amount>[\d,]+(?:\.\d+)?) at (?<counterparty>.+?),',
      ),
    ],
  ),
  Provider(
    'meezan',
    'Meezan',
    ['8079'],
    [
      // A card OTP quotes "PKR n" but moves no money: the purchase comes in its own message.
      Template('mz.otp', 'ignore', r'^your \S+ transaction otp is \d+ '),
      Template('mz.raast', 'debit', _pkr(r'sent to (?<counterparty>.+?) \S+ as raast payment from your ac# ')),
      // Before mz.sent, which matches these messages too but would drop the fee.
      Template(
        'mz.sent.fee',
        'debit',
        _pkr(r'sent to (?<counterparty>.+?) from (?:your )?a/c \S+ of .+? fee: rs\.?\s*(?<fee>[\d,]+(?:\.\d+)?)'),
      ),
      Template('mz.sent.ac', 'debit', _pkr(r'sent to (?<counterparty>.+?) ac# \S+ payment from your ac# ')),
      Template('mz.sent', 'debit', _pkr(r'sent to (?<counterparty>.+?) from (?:your )?a/c ')),
      Template('mz.card', 'debit', _pkr(r'charged at (?<counterparty>.+?) as internet purchase')),
      Template('mz.debited', 'debit', _pkr(r'has been debited at ')),
      Template(
        'mz.raast.in',
        'credit',
        _pkr(r'received from (?<counterparty>.+?) ac# .+? as raast payment to your ac# '),
      ),
      Template('mz.received', 'credit', _pkr(r'received from (?<counterparty>.+?) to a/c ')),
      // A reversal gives back an earlier debit, so it is a credit like the bank's own credits.
      Template('mz.credited', 'credit', _pkr(r'is (?:credited as|reversed into) ')),
    ],
    // Meezan has sent one payment's alert twice, identical, minutes apart. Its date plus its TID
    // identify the payment: a TID alone repeats from day to day.
    ref: r'(?<ref>\d{1,2}-[a-z]{3}-\d{4}.*?tid:\d+)',
  ),
  Provider(
    'jazzcash',
    'JazzCash',
    ['JazzCash'],
    [
      // Only the two promos seen so far. Anything else from this sender that mentions an amount goes to review.
      Template('jc.promo.open', 'ignore', r'^jazzcash account abhi open karein'),
      Template('jc.promo.load', 'ignore', r'^jazzcash se load & bundle'),
    ],
  ),
  Provider(
    'nayapay',
    'NayaPay',
    ['com.nayapay.app'],
    [
      // Money in, as notified (one seen, Dec 7). The name ends at the first full stop that doesn't follow an initial.
      // shortcut: a name ending in an initial ("Ali K.") runs on into the text after it; fix when one shows up.
      Template(
        'np.received',
        'credit',
        r'rs\.? ?(?<amount>[\d,]+(?:\.\d{1,2})?) received from (?<counterparty>.+?)(?<!\b\w)\.(?: |$)',
      ),
      // Money out, the same shape (one seen, Dec 7).
      Template(
        'np.sent',
        'debit',
        r'rs\.? ?(?<amount>[\d,]+(?:\.\d{1,2})?) sent to (?<counterparty>.+?)(?<!\b\w)\.(?: |$)',
      ),
    ],
    channel: 'notif',
  ),
  // The JazzCash app's notifications and receipt screens (one of each seen, Dec 7, both of a Raast transfer out).
  // The SMS provider's key, so both channels fill one JazzCash wallet. com.jazz.jazzworld is the network's own app
  // (bundles, balance), not the wallet.
  Provider(
    'jazzcash',
    'JazzCash',
    ['com.techlogix.mobilinkcustomer'],
    [
      // The receipt, one line per view: it starts with its date, and the paisa stand in a view of their own. Seen
      // "Transferred via RAAST" (to NayaPay) and "Transferred to Other Wallet" (to Easypaisa's bank).
      Template(
        'jc.screen.sent',
        'debit',
        r'(?<date>[a-z]+ \d{1,2}, ?\d{4} at \d{1,2}:\d{2}) transaction successful transferred .+? '
            r'rs\.? ?(?<amount>[\d,]+(?: ?\.\d{1,2})?) transferred to (?<counterparty>.+?) account # ',
      ),
      // It names no one, only the IBAN; the receipt of the same payment gives the name.
      Template(
        'jc.sent',
        'debit',
        r'rs\.? ?(?<amount>[\d,]+(?:\.\d{1,2})?) successfully sent to .+? from your jazzcash account',
      ),
    ],
    channel: 'notif',
    // A receipt opened again is the payment already stored: its date, amount and account identify it. Only a receipt
    // has them. shortcut: two payments of one amount to one account within a minute are taken for one; rare.
    ref: r'(?<ref>[a-z]+ \d{1,2}, ?\d{4} at \d{1,2}:\d{2} transaction successful .+? account # \S+)',
  ),
  // The banks' own apps, from the phone's package list: unconfirmed until one of their notifications arrives. Their
  // SMS providers' keys and names, so a bank's wallet is one wallet and importMessages can check a notification
  // against the text that reports the same payment.
  Provider('meezan', 'Meezan', ['com.ofss.tx.meezan'], [], channel: 'notif'),
  Provider('mashreq', 'Mashreq NEO', ['com.mashreq.pakistan'], [], channel: 'notif'),
];

/// Senders LEDGR never tracks: network promos and SIM-balance notices, and `7220`, a bank the user
/// chose to skip. Known, so they never trigger the first-time prompt, and never read, so their text
/// never reaches the app.
const ignoredSenders = ['Jazz', 'JAZZ OFFER', '7220'];

Provider? providerFor(String sender) {
  for (final p in providers) {
    if (p.senders.contains(sender)) return p;
  }
  return null;
}

// "Rs", "Rs." or "PKR" before a number. \b keeps words that merely end in "rs" ("yours 5") out.
final _rupees = RegExp(r'\b(?:rs\.?|pkr)\s*,?\s*(\d[\d,]*(?:\.\d{1,2})?)', caseSensitive: false);
final _foreign = RegExp(r'\b(?:usd|eur|gbp|aed|sar)\s*\.?\s*\d', caseSensitive: false);

/// The first rupee amount in [body], in paisa. A foreign amount is not read: it would be wrong.
int? findAmount(String body) {
  final m = _rupees.firstMatch(body);
  return m == null ? null : parseMinor(m[1]!);
}

// A receipt lists its items before its total, so the amount written after "total" or "amount paid" beats the first one.
final _total = RegExp(
  r'\b(?:total|amount (?:paid|charged|due)|you paid)\b[^\d\n]{0,25}?(?:rs\.?|pkr)\s*,?\s*(\d[\d,]*(?:\.\d{1,2})?)',
  caseSensitive: false,
);

/// What a receipt comes to, in paisa: the last rupee amount written after "total" or "amount paid", else
/// the first rupee amount. shortcut: a total with no Rs or PKR before it is not found here; the form it
/// fills is checked by the user, so upgrade only if real receipts keep missing.
int? findTotal(String body) {
  final m = _total.allMatches(body).lastOrNull;
  return m == null ? findAmount(body) : parseMinor(m[1]!);
}

/// Whether an unmatched message is worth a look in the review queue.
bool mentionsAmount(String body) => _rupees.hasMatch(body) || _foreign.hasMatch(body);

/// Whether an unparsed message reads as money coming in (the form it fills defaults to an expense).
bool looksLikeCredit(String text) => RegExp(r'received|credited', caseSensitive: false).hasMatch(text);
