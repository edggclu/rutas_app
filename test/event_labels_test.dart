import 'package:flutter_test/flutter_test.dart';
import 'package:telyser_app/domain/event_labels.dart';
import 'package:telyser_app/domain/events/event_data.dart';

void main() {
  test('cada acción se lee en español y sin nombres técnicos', () {
    expect(eventLabel(const DepartureConfirmedEvent()), 'Saliste a la visita');
    expect(eventLabel(const FinishedEvent()), 'Terminaste el trabajo');
    expect(eventLabel(const LeftSiteEvent()), 'Te retiraste');
    expect(eventLabel(const NoteAddedEvent('Dejé la escalera')), 'Agregaste una nota: Dejé la escalera');
    expect(eventLabel(EventData.parse('algo_nuevo', const {})), 'Otra acción');
  });
}
