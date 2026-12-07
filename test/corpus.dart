// Wallet SMS with the result parse() must give. parser_test.dart checks every case and prints
// the parse rate per provider.
//
// The repo is public. These messages follow the layouts of real ones (wording, order and
// punctuation), but every name, amount, account number and reference in them is invented. Raw
// dumps stay in private/. When adding a case, replace names, phone numbers, account numbers and
// transaction IDs with fakes of the same length and shape, and change nothing else.
//
// Covered: Mashreq NEO (8025), Meezan (8079) and the JazzCash promos by text; by app, JazzCash's receipt
// screen and payment notification and NayaPay's money-in and money-out notifications. No JazzCash
// payment text has turned up in the inbox so far.

class Case {
  const Case(this.sender, this.body, this.kind, {this.amountMinor, this.counterparty, this.balanceMinor, this.at});

  /// The exact SMS address, or the app's package name for a notification or a screen.
  final String sender;

  /// Pasted between r''' and ''' so quotes, $ and line breaks survive. A notification is its title, a line
  /// break and its text, as the queue's lines are joined; a screen is one line per view.
  final String body;

  /// 'debit' (fees too), 'credit' (reversals too), 'ignore' (OTP, promo, failed payment: no money
  /// moved), or 'review': parse() must NOT match it (a foreign-currency spend, or a layout with
  /// no template yet), so it waits in the review queue instead of becoming a wrong transaction.
  final String kind;

  /// Paisa: Rs 1,250.50 is 125050. For a debit with a fee, the principal plus the fee.
  final int? amountMinor;
  final String? counterparty;

  /// The balance the message quotes, in paisa.
  final int? balanceMinor;

  /// The payment's own date, where the message writes it (a receipt): 'yyyy-mm-dd hh:mm'.
  final String? at;
}

const corpus = <Case>[
  // Mashreq NEO, Raast transfers out. The fee is part of the debit.
  Case(
    '8025',
    r'''Dear Bilal, PKR 500 with PKR 0 fee sent from ********4821 to ZAIN ABBAS MALIK *******9035 JazzCash / Mobilink Microfinance Bank via RAAST on 04/12/26, 14:07. Trx Ref 2026120414071234''',
    'debit',
    amountMinor: 50000,
    counterparty: 'ZAIN ABBAS MALIK',
  ),
  Case(
    '8025',
    r'''Dear Bilal, PKR 2,500 with PKR 0 fee sent from ********4821 to ZAIN ABBAS MALIK *******9035 JazzCash / Mobilink Microfinance Bank via RAAST on 21/11/26, 09:30. Trx Ref 2026112109301876''',
    'debit',
    amountMinor: 250000,
    counterparty: 'ZAIN ABBAS MALIK',
  ),
  Case(
    '8025',
    r'''Dear Bilal, PKR 1,000 with PKR 5 fee sent from ********4821 to HAMZA RAZA QURESHI **********7712 Faysal Bank via RAAST on 02/11/26, 18:45. Trx Ref 2026110218459921''',
    'debit',
    amountMinor: 100500,
    counterparty: 'HAMZA RAZA QURESHI',
  ),
  Case(
    '8025',
    r'''Dear Bilal, PKR 50 with PKR 0 fee sent from ********4821 to ZAIN ABBAS MALIK *******9035 JazzCash / Mobilink Microfinance Bank via RAAST on 15/10/26, 22:12. Trx Ref 2026101522124410''',
    'debit',
    amountMinor: 5000,
    counterparty: 'ZAIN ABBAS MALIK',
  ),

  // Mashreq NEO, money received.
  Case(
    '8025',
    r'''Dear Customer, PKR 1500.00 was received in ********4821 on 12-NOV-2026 10:15:33. Trx Ref QK4821M7Z''',
    'credit',
    amountMinor: 150000,
  ),
  Case(
    '8025',
    r'''Dear Customer, PKR 250.00 was received in ********4821 on 03-OCT-2026 17:02:11. Trx Ref QK1190B3T''',
    'credit',
    amountMinor: 25000,
  ),
  Case(
    '8025',
    r'''Dear Customer, PKR 20000.00 was received in ********4821 on 28-SEP-2026 12:44:50. Trx Ref QK7733C1A''',
    'credit',
    amountMinor: 2000000,
  ),
  Case(
    '8025',
    r'''Dear Customer, PKR 75.50 was received in ********4821 on 19-AUG-2026 08:20:05. Trx Ref QK5502D9L''',
    'credit',
    amountMinor: 7550,
  ),
  Case(
    '8025',
    r'''Dear Customer, PKR 3000.00 was received in ********4821 on 07-NOV-2026 20:31:09. Trx Ref QK3317F4P''',
    'credit',
    amountMinor: 300000,
  ),

  // Mashreq NEO, debit card in rupees.
  Case(
    '8025',
    r'''Thank you for using Neo Islamic MasterCard Debit Card ending 4821 for PKR 5,400.00 at Acme Notes by Acme, San Francisco,UNITED STATES on 03-OCT-2026 08:11 PM.''',
    'debit',
    amountMinor: 540000,
    counterparty: 'Acme Notes by Acme',
  ),
  Case(
    '8025',
    r'''Thank you for using Neo Islamic MasterCard Debit Card ending 4821 for PKR 350.00 at Careem, Karachi,PAKISTAN on 11-OCT-2026 01:30 PM.''',
    'debit',
    amountMinor: 35000,
    counterparty: 'Careem',
  ),
  Case(
    '8025',
    r'''Thank you for using Neo Islamic MasterCard Debit Card ending 4821 for PKR 1,250.00 at Foodpanda, Lahore,PAKISTAN on 18-OCT-2026 09:05 PM.''',
    'debit',
    amountMinor: 125000,
    counterparty: 'Foodpanda',
  ),

  // Mashreq NEO, declined purchases: no money moved, and they mention "purchase ... of PKR".
  Case(
    '8025',
    r'''Your debit card ending with 4821 has been declined due to insufficient funds in your account for a purchase/cash withdrawal of PKR , 1,250.00, ACMEDOCK, 14-OCT-2026 09:41 AM.''',
    'ignore',
  ),
  Case(
    '8025',
    r'''Your debit card ending with 4821 has been declined due to insufficient funds in your account for a purchase/cash withdrawal of PKR , 5,400.00, ACMEPAY *Notes by Acme, 02-NOV-2026 02:15 PM.''',
    'ignore',
  ),
  Case(
    '8025',
    r'''Your debit card ending with 4821 has been declined due to insufficient funds in your account for a purchase/cash withdrawal of PKR , 5,400.00, Acme Notes by Acme, 02-OCT-2026 02:15 PM.''',
    'ignore',
  ),

  // Mashreq NEO, card OTPs for dollar purchases: no money moved yet.
  Case(
    '8025',
    r'''The OTP is 482913 for USD 20.00 txn at EXAMPLE-COM on your card 4821. Do not share OTP with anyone. Call 042-111-222-333 if not requested by you''',
    'ignore',
  ),
  Case(
    '8025',
    r'''The OTP is 175306 for USD 5.00 txn at SampleApp on your card 4821. Do not share OTP with anyone. Call 042-111-222-333 if not requested by you''',
    'ignore',
  ),

  // Mashreq NEO, card spends in dollars: the message has no rupee figure, so it must go to review.
  Case(
    '8025',
    r'''Thank you for using Neo Islamic MasterCard Debit Card ending 4821 for USD 5.00 at Midjourney Inc (midjourney.com), San Francisco CA,UNITED STATES on 14-AUG-2026 03:20 PM.''',
    'review',
  ),
  Case(
    '8025',
    r'''Thank you for using Neo Islamic MasterCard Debit Card ending 4821 for USD 20.00 at OpenAI (openai.com), San Francisco,UNITED STATES on 21-SEP-2026 11:40 AM.''',
    'review',
  ),

  // Meezan, Raast payments out. The token after the name is the receiver's account, shortened.
  Case(
    '8079',
    r'''PKR 750.00 sent to Z.ABBAS PK12DEMOxx345 as RAAST payment from your AC# xxx4821 of DEMO SC.2 LHR on 04-Nov-2026 at 14:07 TID:481203.''',
    'debit',
    amountMinor: 75000,
    counterparty: 'Z.ABBAS',
  ),
  Case(
    '8079',
    r'''PKR 2,500.00 sent to R.Hassan PK12DEMOxx678 as RAAST payment from your AC# xxx4821 of DEMO SC.2 LHR on 19-Oct-2026 at 09:30 TID:300917.''',
    'debit',
    amountMinor: 250000,
    counterparty: 'R.Hassan',
  ),
  Case(
    '8079',
    r'''PKR 50.00 sent to B.KHAN PK12DEMOxx901 as RAAST payment from your AC# xxx4821 of DEMO SC.2 LHR on 02-Sep-2026 at 21:55 TID:118842.''',
    'debit',
    amountMinor: 5000,
    counterparty: 'B.KHAN',
  ),

  // Meezan, payments out that name the receiving account and carry the bank's phone number.
  Case(
    '8079',
    r'''PKR 1,200.00 sent to S.RAZA AC# PK45xxxST payment from your AC# xxx4821 of DEMO SC.2 LHR on 05-Mar-2026 at 10:15 TID:552031 UAN 021111000111''',
    'debit',
    amountMinor: 120000,
    counterparty: 'S.RAZA',
  ),
  Case(
    '8079',
    r'''PKR 300.00 sent to A.IQBAL AC# PK45xxxST payment from your AC# xxx4821 of DEMO SC.2 LHR on 06-Mar-2026 at 18:42 TID:552877 UAN 021111000111''',
    'debit',
    amountMinor: 30000,
    counterparty: 'A.IQBAL',
  ),

  // Meezan, transfers to another bank. A fee is part of the debit.
  Case(
    '8079',
    r'''PKR 5,000.00 sent to M KAMRAN ACME MICRO FINANCE-xxxBANK from A/C xxx4821 of DEMO SC.2 LHR on 07-Apr-2026 at 16:40 Fee: Rs.5 TID:664120''',
    'debit',
    amountMinor: 500500,
    counterparty: 'M KAMRAN ACME MICRO FINANCE-xxxBANK',
  ),
  Case(
    '8079',
    r'''PKR 12,000.00 sent to Z ABBAS ACME BANK-xxxBANK from A/C xxx4821 of DEMO SC.2 LHR on 14-May-2026 at 11:20 Fee: Rs.2 TID:700555''',
    'debit',
    amountMinor: 1200200,
    counterparty: 'Z ABBAS ACME BANK-xxxBANK',
  ),
  Case(
    '8079',
    r'''PKR 3,000.00 sent to Mr BILAL (Acme AC from your A/C xxx4821 of DEMO SC.2 LHR on 09-Mar-2026 at 12:30 TID:771245''',
    'debit',
    amountMinor: 300000,
    counterparty: 'Mr BILAL (Acme AC',
  ),

  // Meezan, card purchases on the internet and debit alerts (some alerts carry no TID).
  Case(
    '8079',
    r'''PKR 1,450.00 charged at FOODPANDA as internet purchase, from A/C xxx4821 (DEMO SC.2 LHR) on 11-Jun-2026 at 20:11''',
    'debit',
    amountMinor: 145000,
    counterparty: 'FOODPANDA',
  ),
  Case(
    '8079',
    r'''PKR 350.00 charged at WWW.DEMOSHOP.COM as internet purchase, from A/C xxx4821 (DEMO SC.2 LHR) on 14-Mar-2026 at 18:05''',
    'debit',
    amountMinor: 35000,
    counterparty: 'WWW.DEMOSHOP.COM',
  ),
  Case(
    '8079',
    r'''PKR 2,000.00 has been debited at 18:45 on 21-May-2026 TID:339911, If you have not done this transaction, please inform us at 021111000111''',
    'debit',
    amountMinor: 200000,
  ),
  Case(
    '8079',
    r'''PKR 1,500.00 has been debited at 13:20 on 02-Sep-2026, If you have not done this transaction, please inform us at 021111000111''',
    'debit',
    amountMinor: 150000,
  ),

  // Meezan, money received, a reversal, and credits from the bank.
  Case(
    '8079',
    r'''PKR 500.00 received from Z.ABBAS AC# xxxPYMT PK12DEMO12345 as RAAST payment to your AC# 0123456789 of DEMO SC.2 LHR on 06-Jun-2026 at 11:02''',
    'credit',
    amountMinor: 50000,
    counterparty: 'Z.ABBAS',
  ),
  Case(
    '8079',
    r'''PKR 15,000.00 received from Z.ABBAS AC# xxxPYMT PK12DEMO12345 as RAAST payment to your AC# 0123456789 of DEMO SC.2 LHR on 28-Mar-2026 at 15:48''',
    'credit',
    amountMinor: 1500000,
    counterparty: 'Z.ABBAS',
  ),
  Case(
    '8079',
    r'''PKR 1,000.00 received from Z ABBAS ACME-IBFT to A/C xxx4821 of DEMO SC.2 LHR on 12-May-2026 at 09:15''',
    'credit',
    amountMinor: 100000,
    counterparty: 'Z ABBAS ACME-IBFT',
  ),
  Case(
    '8079',
    r'''PKR 1,200.00 is reversed into your A/C xxx4821 of DEMO SC.2 LHR on 05-Mar-2026 at 10:16 TID:552031''',
    'credit',
    amountMinor: 120000,
  ),
  Case(
    '8079',
    r'''PKR 20.00 is credited as Alert Charges Waiver Fee in your A/C xxx4821 of DEMO SC.2 LHR on 30-Sep-2026 at 09:00.''',
    'credit',
    amountMinor: 2000,
  ),

  // Meezan, card OTPs: they quote "PKR n" but no money has moved yet.
  Case(
    '8079',
    r'''Your Verified-Secure transaction OTP is 4829 for Amount PKR 5.00 using Visa Card 412345*******678 at www.demoshop.example. Valid for 5 mins.''',
    'ignore',
  ),
  Case(
    '8079',
    r'''Your Verified-Secure transaction OTP is 7310 for Amount PKR 1,450.00 using Visa Card 4123 at WWW-DEMOSHOP-COM. Valid for 5 mins.''',
    'ignore',
  ),

  // JazzCash: only promos have turned up from this sender.
  Case(
    'JazzCash',
    r'''JazzCash account abhi open karein aur Rs.500 hasil karein! Rs.200 foran + Rs.300, 7 din tuk. App: https://jazzconsumerapp.page.link/invite''',
    'ignore',
  ),
  Case(
    'JazzCash',
    r'''JazzCash se Load & Bundle karein or poori raqam wapas payein! Max Rs.500 tak. App: https://play.google.com/store/apps/details?id=com.techlogix.mobilinkcustomer''',
    'ignore',
  ),

  // JazzCash's receipt screen and its notification, of one Raast transfer out (seen Dec 7). The receipt
  // has the paisa in a view of their own and names who was paid; the notification only the IBAN. The two
  // words masked in the receipt's last lines are made up.
  Case(
    'com.techlogix.mobilinkcustomer',
    r'''December 3,2026 at 14:05
Transaction Successful
Transferred via RAAST
Rs. 2,500
.50
transferred to
HAMZA TARIQ ALI SHAH
Account # PK******************7731
NayaPay
View Details
Proudly sent via
Never share your MPIN with anyone''',
    'debit',
    amountMinor: 250050,
    counterparty: 'HAMZA TARIQ ALI SHAH',
    at: '2026-12-03 14:05',
  ),
  // The same receipt for a transfer to another wallet; the words of the bank's name were masked and are made up.
  Case(
    'com.techlogix.mobilinkcustomer',
    r'''December 5,2026 at 09:12
Transaction Successful
Transferred to Other Wallet
Rs. 750
.00
transferred to
HAMZA TARIQ ALI SHAH
Account # *******4410
TELENOR MICRO FINANCE BANK LIMITED
View Details
Proudly sent via
Never share your MPIN with anyone''',
    'debit',
    amountMinor: 75000,
    counterparty: 'HAMZA TARIQ ALI SHAH',
    at: '2026-12-05 09:12',
  ),
  Case(
    'com.techlogix.mobilinkcustomer',
    r'''RAAST Payment
Rs. 2500.5 successfully sent to RAAST IBAN: PK47NAYA0000001234567890 from your JazzCash account.''',
    'debit',
    amountMinor: 250050,
  ),

  // NayaPay, money out (seen Dec 7). The title's words and the sentence after the name are made up, as below.
  Case(
    'com.nayapay.app',
    r'''Send it off 💸
Rs. 50 sent to Hamza Tariq Ali Shah. Your wallet's feeling lighter now.''',
    'debit',
    amountMinor: 5000,
    counterparty: 'Hamza Tariq Ali Shah',
  ),

  // NayaPay, money in (seen Dec 7). The title and the sentence after the name were masked, so their
  // words are made up; the second case's initial is the shape a name can take.
  Case(
    'com.nayapay.app',
    r'''Cha-ching! 🤑
Rs. 2,500.50 received from Hamza Tariq Ali Shah. Enjoy the freedom of zero hassle banking.''',
    'credit',
    amountMinor: 250050,
    counterparty: 'Hamza Tariq Ali Shah',
  ),
  Case(
    'com.nayapay.app',
    r'''Cha-ching! 🤑
Rs. 750 received from M. Usman Riaz. Enjoy the freedom of zero hassle banking.''',
    'credit',
    amountMinor: 75000,
    counterparty: 'M. Usman Riaz',
  ),
];
