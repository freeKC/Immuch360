import 'dart:math';

import 'package:flutter/material.dart';

/// Flutter's range calendar does not show its dates at more than this text scale
const _maxTextScale = 1.3;

/// What Flutter's range calendar leaves on each side of its dates on a phone in portrait: the indent under the close
/// button, smaller on a narrow screen, and the button of the text entry
double _sidesOf(double width) => (width < 360 ? 42 : 72) + 64;

/// The builder of [showDateRangePicker] in the app: the two dates at the top of the calendar, in the largest text that
/// shows both of them whole, up to the size of the theme.
///
/// Flutter gives the start date all the width it asks for and the end date what is left. With the titles of the app, a
/// range over two years ("Dec 1, 2026 – Jan 15, 2027", what Last month is in January) left the end date cut on a phone,
/// or without any room with a larger text.
Widget fitRangePickerHeader(BuildContext context, Widget? child) {
  final theme = DatePickerTheme.of(context);
  final style = theme.rangePickerHeaderHeadlineStyle ?? Theme.of(context).textTheme.titleLarge!;
  final width = MediaQuery.widthOf(context);
  final room = width - _sidesOf(width);
  final need = _widestRange(context, style);
  // With and without enough room, so that the calendar keeps the days picked when the screen turns
  return DatePickerTheme(
    data: theme.copyWith(
      rangePickerHeaderHeadlineStyle: style.copyWith(fontSize: style.fontSize! * min(1, room / need)),
    ),
    child: child!,
  );
}

/// The width of the longest range the calendar can show, whatever days are picked while it is open: two dates with
/// their year, in the longest month of the language, with the widest digits
double _widestRange(BuildContext context, TextStyle style) {
  final localizations = MaterialLocalizations.of(context);
  // As Text does with the bold text of the phone settings
  final drawn = MediaQuery.boldTextOf(context) ? style.copyWith(fontWeight: FontWeight.bold) : style;
  final painter = TextPainter(
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: _maxTextScale),
    locale: Localizations.maybeLocaleOf(context),
  );
  double widthOf(String text) {
    painter
      ..text = TextSpan(text: text, style: drawn)
      ..layout();
    return painter.width;
  }

  final dates = [
    for (var month = 1; month <= 12; month++) widthOf(localizations.formatShortDate(DateTime(2000, month, 20))),
  ];
  final need = 2 * dates.reduce(max) + widthOf(' – ');
  painter.dispose();
  return need;
}
