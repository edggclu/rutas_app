import 'events/event_data.dart';

/// Cómo se lee una acción en la pantalla de lo que falta por enviar. Sin `default`: si se agrega una
/// acción nueva, el compilador pide su texto.
String eventLabel(EventData event) => switch (event) {
      DepartureConfirmedEvent() => 'Saliste a la visita',
      MissingItemsEvent() => 'Avisaste lo que te falta',
      ItemsObtainedEvent() => 'Conseguiste lo que te faltaba',
      ArrivedEvent() => 'Llegaste',
      NoAnswerReportedEvent() => 'Avisaste que no te abren',
      ClientContactedEvent() => 'Buscaste al contacto',
      OfficeCalledEvent() => 'Llamaste a la oficina',
      NoAnswerConfirmedEvent() => 'Te retiraste: no te atendieron',
      ExtraAddedEvent(:final name) => 'Agregaste un extra: $name',
      RequestAddedEvent(:final description) => 'Anotaste una solicitud: $description',
      RouteDelayReportedEvent() => 'Avisaste de un retraso',
      WarrantyDocumentedEvent() => 'Documentaste la garantía',
      FinishedEvent() => 'Terminaste el trabajo',
      ContinueTomorrowEvent() => 'Marcaste Sigo otro día',
      BlockedEvent() => 'Marcaste No pude seguir',
      HelpRequestedEvent() => 'Pediste ayuda',
      LeftSiteEvent() => 'Te retiraste',
      NoteAddedEvent(:final text) => 'Agregaste una nota: $text',
      UnknownEvent() => 'Otra acción',
    };
