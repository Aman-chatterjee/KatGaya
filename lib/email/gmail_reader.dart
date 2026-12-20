import 'dart:isolate';

import 'package:enough_mail/imap.dart';

import 'mail_text.dart';

/// The only server KatGaya ever connects to, and only over TLS.
const gmailHost = 'imap.gmail.com';
const gmailPort = 993;

/// One email, reduced to what KatGaya reads.
class MailItem {
  const MailItem({
    required this.uid,
    required this.from,
    required this.fromName,
    required this.subject,
    required this.date,
    required this.text,
  });

  final int uid;

  /// Sender's address, lower case ("alerts@hdfcbank.net").
  final String from;
  final String fromName;
  final String subject;
  final DateTime date;

  /// The body as plain text (HTML turned into lines).
  final String text;
}

/// What one check found.
class MailBatch {
  const MailBatch(this.uidValidity, this.lastUid, this.items);
  final int uidValidity;
  final int lastUid;
  final List<MailItem> items;
}

/// What to look for.
class MailQuery {
  const MailQuery({
    required this.address,
    required this.password,
    required this.query,
    this.afterUid = 0,
    this.uidValidity = 0,
    this.limit = 600,
  });

  final String address;
  final String password;

  /// Gmail search words ("from:(hdfcbank.net OR ...) after:2026/09/20").
  final String query;

  /// Only mail after this one (0: all that match).
  final int afterUid;

  /// The mailbox's id last time; if Gmail changed it, everything is read again.
  final int uidValidity;
  final int limit;
}

class MailLoginError implements Exception {
  const MailLoginError();
}

/// Reads matching mail from Gmail, read-only, off the main thread.
Future<MailBatch> readGmail(MailQuery q) => Isolate.run(() => _read(q));

/// Larger emails (with PDFs attached) have only their text fetched.
const _wholeUpTo = 300 * 1024;

Future<MailBatch> _read(MailQuery q) async {
  final client = ImapClient(
    defaultResponseTimeout: const Duration(seconds: 60),
    defaultWriteTimeout: const Duration(seconds: 30),
  );
  try {
    await client.connectToServer(gmailHost, gmailPort, isSecure: true);
    try {
      await client.login(q.address, q.password);
    } on ImapException {
      throw const MailLoginError();
    }
    // "All Mail" holds archived mail too; EXAMINE opens it read-only, and
    // every fetch uses BODY.PEEK, so nothing is even marked as read.
    final boxes = await client.listMailboxes(recursive: true);
    final box = boxes.where((b) => b.hasFlag(MailboxFlag.all)).firstOrNull ??
        boxes.firstWhere((b) => b.isInbox || b.path.toUpperCase() == 'INBOX');
    final opened = await client.examineMailbox(box);
    final validity = opened.uidValidity ?? 0;
    final after = validity == q.uidValidity ? q.afterUid : 0;

    final search = await client.uidSearchMessages(
      searchCriteria: '${after > 0 ? 'UID ${after + 1}:* ' : ''}X-GM-RAW ${_quote(q.query)}',
    );
    var uids = (search.matchingSequence?.toList() ?? const <int>[]).where((u) => u > after).toList()..sort();
    // Newest first if there are too many.
    if (uids.length > q.limit) uids = uids.sublist(uids.length - q.limit);
    final items = <MailItem>[];
    for (var i = 0; i < uids.length; i += 25) {
      final chunk = uids.sublist(i, i + 25 > uids.length ? uids.length : i + 25);
      final heads = await client.uidFetchMessages(
          MessageSequence.fromIds(chunk, isUid: true), '(UID RFC822.SIZE BODYSTRUCTURE BODY.PEEK[HEADER])');
      for (final head in heads.messages) {
        final uid = head.uid;
        if (uid == null) continue;
        String? text;
        try {
          text = await _bodyText(client, head, uid);
        } catch (_) {
          text = null;
        }
        final from = head.from?.firstOrNull;
        items.add(MailItem(
          uid: uid,
          from: (from?.email ?? '').toLowerCase(),
          fromName: from?.personalName ?? '',
          subject: head.decodeSubject() ?? '',
          date: (head.decodeDate() ?? DateTime.now()).toLocal(),
          text: text ?? '',
        ));
      }
    }
    final last = uids.isEmpty ? after : uids.last;
    return MailBatch(validity, last, items);
  } finally {
    try {
      await client.logout();
    } catch (_) {}
    try {
      await client.disconnect();
    } catch (_) {}
  }
}

Future<String?> _bodyText(ImapClient client, MimeMessage head, int uid) async {
  if ((head.size ?? 0) <= _wholeUpTo) {
    final full = await client.uidFetchMessage(uid, 'BODY.PEEK[]');
    final m = full.messages.firstOrNull;
    if (m == null) return null;
    final plain = m.decodeTextPlainPart();
    if (plain != null && plain.trim().length > 40) return cleanMailText(plain);
    final html = m.decodeTextHtmlPart();
    return html == null ? plain : htmlToText(html);
  }
  // Only the text part of a big email, never its attachments.
  final body = head.body;
  if (body == null) return null;
  final part = body.findFirst(MediaSubtype.textHtml) ?? body.findFirst(MediaSubtype.textPlain);
  final id = part?.fetchId;
  if (part == null || id == null) return null;
  final res = await client.uidFetchMessage(uid, 'BODY.PEEK[$id]');
  final text = res.messages.firstOrNull?.getPart(id)?.decodeContentText();
  if (text == null) return null;
  return part.contentType?.mediaType.sub == MediaSubtype.textHtml ? htmlToText(text) : cleanMailText(text);
}

String _quote(String s) => '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';
