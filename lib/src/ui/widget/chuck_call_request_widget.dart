import 'dart:convert';

import 'package:chuck_interceptor/src/helper/chuck_snack_bar_helper.dart';
import 'package:chuck_interceptor/src/model/chuck_http_call.dart';
import 'package:chuck_interceptor/src/theme/chuck_theme.dart';
import 'package:chuck_interceptor/src/ui/widget/chuck_base_call_details_widget.dart';
import 'package:chuck_interceptor/src/utils/chuck_jwt.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

class ChuckCallRequestWidget extends StatefulWidget {
  const new(this.call, {super.key});

  final ChuckHttpCall call;

  @override
  State<StatefulWidget> createState() => _ChuckCallRequestWidget();
}

class _ChuckCallRequestWidget extends ChuckBaseCallDetailsWidgetState<ChuckCallRequestWidget> {
  ChuckHttpCall get _call => widget.call;

  @override
  Widget build(BuildContext context) {
    if (_call.request == null) {
      return Center(
        child: Text('No request data available', style: TextStyle(color: context.chuckTheme.secondaryText)),
      );
    }

    final request = _call.request!;
    final String contentType = getContentType(request.headers) ?? 'Unknown';
    final queryParams = request.queryParameters;
    final headers = request.headers;
    final dynamic body = request.body;
    final String bodyContent = formatBody(body, contentType);
    final Map<String, ChuckJwt> tokens = ChuckJwt.fromHeaders(headers);

    return ListView(
      padding: getDetailsListPadding(context),
      children: [
        buildCardSection(
          title: 'Request Info',
          children: [
            getListRow('Started:', request.time.toString()),
            getListRow('Bytes Sent:', formatBytes(request.size)),
            getListRow('Content-Type:', contentType, copyable: true),
          ],
        ),
        if (queryParams.isNotEmpty)
          buildCardSection(
            title: 'Query Parameters (${queryParams.length})',
            children: queryParams.entries
                .map((e) => getListRow('${e.key}:', e.value.toString(), copyable: true))
                .toList(),
          ),
        buildCardSection(
          title: 'Request Headers (${headers.length})',
          children: headers.isEmpty
              ? [Text('No headers', style: TextStyle(fontSize: 13, color: context.chuckTheme.secondaryText))]
              : headers.entries.map((e) => getListRow('${e.key}:', e.value.toString(), copyable: true)).toList(),
        ),
        for (final MapEntry<String, ChuckJwt> token in tokens.entries) _buildJwtSection(token.key, token.value),
        if (request.formDataFields?.isNotEmpty ?? false)
          buildCardSection(
            title: 'Form Data Fields (${request.formDataFields!.length})',
            children: request.formDataFields!.map((f) => getListRow('${f.name}:', f.value, copyable: true)).toList(),
          ),
        if (request.formDataFiles?.isNotEmpty ?? false)
          buildCardSection(
            title: 'Form Data Files (${request.formDataFiles!.length})',
            children: request.formDataFiles!
                .map((f) => getListRow(f.fileName ?? 'file', '${f.contentType} • ${f.length} B'))
                .toList(),
          ),
        buildCardSection(
          title: 'Request Body',
          trailing: bodyContent.isNotEmpty && bodyContent != 'Body is empty'
              ? InkWell(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: bodyContent));
                    ChuckSnackBarHelper.show(
                      context,
                      'Request body copied to clipboard',
                      duration: const Duration(seconds: 1),
                    );
                  },
                  borderRadius: BorderRadius.circular(4),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.copy, size: 13, color: context.chuckTheme.accent),
                        const SizedBox(width: 4),
                        Text(
                          'Copy',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: context.chuckTheme.accent),
                        ),
                      ],
                    ),
                  ),
                )
              : null,
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: context.chuckTheme.cardBackground,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: context.chuckTheme.surfaceBorder, width: 0.5),
              ),
              child: SelectableText(
                bodyContent,
                style: TextStyle(fontSize: 12, fontFamily: 'monospace', color: context.chuckTheme.primaryText),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Decoded JWT of one header. Display only: the signature is not verified.
  Widget _buildJwtSection(String headerName, ChuckJwt jwt) {
    final DateTime now = DateTime.now();
    final Duration? left = jwt.timeLeft(now);
    final String pretty = const JsonEncoder.withIndent('  ').convert({'header': jwt.header, 'payload': jwt.payload});
    return buildCardSection(
      title: 'JWT ($headerName)',
      children: [
        if (jwt.algorithm != null) getListRow('Algorithm:', jwt.algorithm!),
        if (jwt.type != null) getListRow('Type:', jwt.type!),
        if (jwt.keyId != null) getListRow('Key Id:', jwt.keyId!, copyable: true),
        if (jwt.subject != null) getListRow('Subject:', jwt.subject!, copyable: true),
        if (jwt.issuer != null) getListRow('Issuer:', jwt.issuer!, copyable: true),
        if (jwt.audience.isNotEmpty) getListRow('Audience:', jwt.audience.join(', ')),
        if (jwt.issuedAt != null) getListRow('Issued At:', jwt.issuedAt!.toLocal().toString()),
        if (jwt.notBefore != null) getListRow('Not Before:', jwt.notBefore!.toLocal().toString()),
        if (jwt.expiresAt != null) getListRow('Expires At:', jwt.expiresAt!.toLocal().toString()),
        if (left != null)
          getListRow(
            'Status:',
            jwt.isExpired(now) ? 'Expired ${_formatDuration(-left)} ago' : 'Valid for ${_formatDuration(left)}',
          ),
        Text('Signature not verified', style: TextStyle(fontSize: 12, color: context.chuckTheme.secondaryText)),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: context.chuckTheme.cardBackground,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: context.chuckTheme.surfaceBorder, width: 0.5),
          ),
          child: SelectableText(
            pretty,
            style: TextStyle(fontSize: 12, fontFamily: 'monospace', color: context.chuckTheme.primaryText),
          ),
        ),
      ],
    );
  }

  static String _formatDuration(Duration duration) {
    if (duration.inDays > 0) {
      return '${duration.inDays}d ${duration.inHours % 24}h';
    }
    if (duration.inHours > 0) {
      return '${duration.inHours}h ${duration.inMinutes % 60}m';
    }
    if (duration.inMinutes > 0) {
      return '${duration.inMinutes}m ${duration.inSeconds % 60}s';
    }
    return '${duration.inSeconds}s';
  }
}
