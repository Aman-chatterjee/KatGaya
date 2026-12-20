import 'package:flutter/foundation.dart';

import '../capture/ingest.dart';
import '../core/money.dart';
import '../capture/parser.dart';
import '../data/models.dart';
import '../data/repository.dart';
import 'sms_model.dart';

/// The model's categories mapped to KatGaya's (null = keep the rules' guess).
const modelCategoryMap = <String, String?>{
  'food_delivery': 'food',
  'dining': 'food',
  'groceries': 'groceries',
  'shopping': 'shopping',
  'travel': 'travel',
  'fuel': 'fuel',
  'bills_utilities': 'bills',
  'recharge': 'bills',
  'rent': 'rent',
  'emi_loan': 'emi',
  'insurance': 'insurance',
  'health': 'health',
  'entertainment': 'entertainment',
  'education': 'education',
  'salary_income': 'salary',
  'refund': 'refund',
  'investment': 'investment',
  'transfer_p2p': 'from_people', // money in only; kind check drops it for money out
  'cash_withdrawal': null,
  'other': null,
};


/// The message text the model should read for [t]: the bank SMS when the
/// transaction was put together from a notification and an SMS.
String messageFor(Txn t) {
  final parts = t.raw.split('\n\n').where((p) => p.trim().isNotEmpty).toList();
  if (parts.isEmpty) return '';
  return t.source == TxSource.sms ? parts.first : parts.last;
}

/// True if [paise] is written in [text] ("1,850.00", "1850", "Rs.1850.5").
bool textHasAmount(String text, int paise) {
  final plain = text.replaceAll(',', '');
  for (final m in RegExp(r'\d+(?:\.\d{1,2})?').allMatches(plain)) {
    final v = double.tryParse(m.group(0)!);
    if (v != null && (v * 100).round() == paise) return true;
  }
  return false;
}

/// What a model reading changed.
enum ModelVerdict { removed, improved, unchanged, mismatch }

/// Sends [t] back to Review with the AI's [note] (kept next to yours).
void _backToReview(Repository repo, Txn t, String note) {
  final mine = t.note.split('\n').where((l) => !l.startsWith(aiNotePrefix)).join('\n').trim();
  repo.saveTxn(t.copyWith(
    // Review is this month only; an older one keeps the note for when you open it.
    isNew: t.isNew || Ingestor.inReviewMonth(t.occurredAt, DateTime.now()),
    note: [if (mine.isNotEmpty) mine, aiNote(note)].join('\n'),
  ));
}

/// Applies the model's reading to a captured transaction.
///
/// Not yet reviewed: the model may fix the title, category and missing
/// balance, and remove messages where no money moved.
/// Already reviewed: what you accepted is never changed silently; when the
/// model disagrees, the transaction goes back to Review with its reason.
/// It never changes the amount or direction itself: those go to Review.
ModelVerdict applyReading(Repository repo, Txn t, ModelReading r, {String output = '', int ms = 0}) {
  final text = messageFor(t);

  if (r.noMoneyMoved && t.source != TxSource.manual && t.type != TxType.transfer) {
    if (t.isNew) {
      repo.batch(() {
        repo.recordModelCheck(t, state: 2, cls: r.smsClass, output: output, ms: ms);
        repo.deleteTxn(t.id);
      });
      return ModelVerdict.removed;
    }
    final why = switch (r.smsClass) {
      'failed_transaction' => 'a failed payment',
      'otp' => 'an OTP',
      'promo' => 'an offer',
      'scam' => 'a scam message',
      _ => 'a reminder',
    };
    repo.batch(() {
      _backToReview(repo, t, 'This looks like $why, not money moving. Swipe left if so.');
      repo.recordModelCheck(t, state: 1, cls: r.smsClass, output: output, ms: ms);
    });
    return ModelVerdict.mismatch;
  }
  if (!r.isTransaction) {
    repo.recordModelCheck(t, state: 1, cls: r.smsClass, output: output, ms: ms);
    return ModelVerdict.unchanged;
  }

  final debit = t.type == TxType.expense;
  final agrees = r.amount == t.amount && (r.isDebit == null || r.isDebit == debit);
  if (!agrees) {
    // Only when the model's amount is really in the message.
    if (r.amount != null && textHasAmount(text, r.amount!)) {
      final dir = (r.isDebit ?? debit) ? 'money out' : 'money in';
      repo.batch(() {
        _backToReview(repo, t, 'Reads this as ${formatMoney(r.amount!)} $dir. Tap to fix if so.');
        repo.recordModelCheck(t, state: 1, cls: 'mismatch', output: output, ms: ms);
      });
    } else {
      repo.recordModelCheck(t, state: 1, cls: 'mismatch', output: output, ms: ms);
    }
    return ModelVerdict.mismatch;
  }
  // Something you already accepted: only fill in what's missing.
  if (!t.isNew && !(t.categoryId?.startsWith('other') ?? true)) {
    repo.recordModelCheck(t, state: 1, cls: r.smsClass, output: output, ms: ms);
    return ModelVerdict.unchanged;
  }

  var title = t.title;
  String? category = t.categoryId;
  final merchant = cleanMerchantName(r.merchant);
  // "Two-wheeler insurance · ICICI Lombard" from the rules is kept.
  final rulesHint = t.title.contains(' · ');
  if (merchant.isNotEmpty && !rulesHint) title = merchant;

  // Only a category of the right kind: money out never gets an income
  // category ("Money from people") and the other way round.
  final cats = repo.categoryMap();
  bool fits(String? id) =>
      id != null && cats[id] != null && (cats[id]!.kind == TxType.expense) == debit;
  final learned = repo.learnedCategory(merchantKey(title));
  final mapped = modelCategoryMap[r.category];
  if (fits(learned)) {
    category = learned;
  } else if (fits(mapped) &&
      !(mapped == 'investment' && (looksLikeCardSpend(t.raw) || !looksLikeInvestment(title, t.raw)))) {
    category = mapped;
  }

  final changed = title != t.title || category != t.categoryId;
  repo.batch(() {
    if (changed) {
      repo.saveTxn(t.copyWith(title: title, categoryId: () => category));
    }
    // A balance the rules missed, if it really is in the message.
    if (r.balance != null && textHasAmount(text, r.balance!)) {
      final a = repo.account(t.accountId);
      if (a != null && a.kind == AccountKind.bank) {
        repo.addSnapshot(a.id, t.occurredAt, SnapshotKind.balance, r.balance!,
            source: t.source.name);
      }
    }
    repo.recordModelCheck(t, state: 1, cls: r.smsClass, output: output, ms: ms);
  });
  return changed ? ModelVerdict.improved : ModelVerdict.unchanged;
}

/// Reads unreviewed captures with the on-device model, one at a time, in
/// the background while the app is open.
class ModelReviewer extends ChangeNotifier {
  ModelReviewer._();
  static final instance = ModelReviewer._();

  bool running = false;
  int done = 0;
  int total = 0;
  int removed = 0;
  int improved = 0;
  int found = 0;
  int flagged = 0;
  String? error;
  bool _stop = false;

  static bool enabled(Repository repo) => repo.meta('ai_enabled') != '0';
  static void setEnabled(Repository repo, bool on) => repo.setMeta('ai_enabled', on ? '1' : '0');

  void stop() => _stop = true;

  Future<void> run(Repository repo, {SmsModel? model}) async {
    if (running || !enabled(repo)) {
      debugPrint('KG: model skipped (running=$running, enabled=${enabled(repo)})');
      return;
    }
    final m = model ?? SmsModel.instance;
    final status = await m.status();
    debugPrint('KG: model file present=${status.present} size=${status.sizeBytes} '
        'pending=${repo.pendingModelCount()}');
    if (!status.present) return;
    running = true;
    _stop = false;
    error = null;
    done = removed = improved = found = flagged = 0;
    total = repo.pendingModelCount() + repo.modelInboxCount();
    final ingestor = Ingestor(repo);
    notifyListeners();
    try {
      while (!_stop) {
        // 1. Messages the rules couldn't read: maybe a missed payment.
        final skipped = repo.modelInbox(limit: 1);
        if (skipped.isNotEmpty) {
          final s = skipped.first;
          final res = await m.read(s.sender, s.text);
          if (res.raw.startsWith('error:')) {
            error = res.raw.substring(7);
            break;
          }
          final r = res.reading;
          var state = 1;
          if (r != null && r.isTransaction) {
            final msg = CapturedMessage(
              key: s.key,
              source: TxSource.values.byName(s.source),
              sender: s.sender,
              text: s.text,
              time: s.at,
            );
            final outcome = ingestor.ingestModelReading(msg, r);
            if (outcome == IngestOutcome.added || outcome == IngestOutcome.paired) {
              state = 2;
              found++;
            }
          }
          repo.markModelInbox(s.key, state: state, cls: r?.smsClass ?? 'unreadable', output: res.raw, ms: res.ms);
          done++;
          notifyListeners();
          continue;
        }

        // 2. Everything the rules added: check it.
        final next = repo.pendingModelChecks(limit: 1);
        if (next.isEmpty) break;
        final (:txn, :sender) = next.first;
        final text = messageFor(txn);
        if (text.isEmpty) {
          repo.recordModelCheck(txn, state: 1, cls: 'no_text');
        } else {
          final res = await m.read(sender, text);
          if (res.raw.startsWith('error:')) {
            // The engine itself failed; try again next time.
            error = res.raw.substring(7);
            break;
          } else if (res.reading == null) {
            repo.recordModelCheck(txn, state: 1, cls: 'unreadable', output: res.raw, ms: res.ms);
          } else {
            switch (applyReading(repo, txn, res.reading!, output: res.raw, ms: res.ms)) {
              case ModelVerdict.removed:
                removed++;
              case ModelVerdict.improved:
                improved++;
              case ModelVerdict.mismatch:
                flagged++;
              case ModelVerdict.unchanged:
                break;
            }
          }
        }
        done++;
        notifyListeners();
      }
    } catch (e) {
      error = '$e';
    } finally {
      debugPrint('KG: model done $done/$total, found $found, removed $removed, '
          'improved $improved, flagged $flagged, error=$error');
      // Give the ~700 MB back to the phone until there's more to read.
      await m.unload();
      running = false;
      notifyListeners();
    }
  }
}

/// One-time fix: payments the AI filed under Investments though nothing in
/// the message says so (SBI's "Download YONO" advert, people's names) go
/// back to the category the rules give them. Yours stay.
int fixAiInvestments(Repository repo) {
  var n = 0;
  repo.batch(() {
    for (final t in repo.transactions()) {
      if (t.type != TxType.expense || t.categoryId != 'investment' || t.raw.isEmpty) continue;
      if (t.source == TxSource.manual) continue;
      if (repo.learnedCategory(merchantKey(t.title)) == 'investment') continue;
      if (looksLikeInvestment(t.title, t.raw)) continue;
      final guess = guessCategory(t.title, t.raw, Direction.debit);
      repo.saveTxn(t.copyWith(categoryId: () => guess ?? 'other_expense'));
      n++;
    }
  });
  return n;
}
