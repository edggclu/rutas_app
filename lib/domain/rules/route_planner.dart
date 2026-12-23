import 'dart:math' as math;

import '../models/enums.dart';
import '../models/geo_point.dart';
import '../models/models.dart';
import '../models/route_path.dart';

/// Distancia en línea recta entre dos puntos, en km (fórmula de haversine). Es una aproximación
/// de la distancia por carretera, suficiente para comparar qué visita queda más cerca.
double distanceKm(GeoPoint a, GeoPoint b) {
  const earthKm = 6371.0;
  double rad(double deg) => deg * math.pi / 180;
  final dLat = rad(b.lat - a.lat);
  final dLng = rad(b.lng - a.lng);
  final h = math.pow(math.sin(dLat / 2), 2) +
      math.cos(rad(a.lat)) * math.cos(rad(b.lat)) * math.pow(math.sin(dLng / 2), 2);
  return 2 * earthKm * math.asin(math.sqrt(h));
}

/// La ubicación de la visita, o null si el servidor no la mandó.
GeoPoint? pointOf(Visit v) {
  final lat = v.place.lat;
  final lng = v.place.lng;
  return lat == null || lng == null ? null : GeoPoint(lat, lng);
}

/// La ruta del día que ve el técnico. El orden lo calcula la app ([dayOrder]) y el técnico puede
/// elegir con qué visita empezar.
class RoutePlan {
  const RoutePlan({
    required this.active,
    required this.ordered,
    required this.done,
    required this.start,
    required this.legsKm,
    required this.suggestedFirstId,
  });

  final List<Visit> active; // la suya que va En camino o En sitio (ya no se reordena)
  final List<Visit> ordered; // las que faltan, en el orden de la ruta
  final List<Visit> done; // las cerradas: ya no cuentan para la ruta
  final GeoPoint? start; // de dónde sale la ruta (donde está el técnico o la oficina)
  final List<double?> legsKm; // km desde el punto anterior a cada visita de [ordered]
  final int? suggestedFirstId; // con cuál empezaría el algoritmo, sin importar lo que se eligió

  /// La siguiente visita que le toca marcar. Las que solo acompaña las marca su responsable.
  Visit? get next => ordered.where((v) => v.responsible).firstOrNull;

  /// Todas las visitas en el orden en que se muestran: la activa, las que faltan y las cerradas.
  List<Visit> get all => [...active, ...ordered, ...done];

  /// ¿La primera visita es distinta de la que sugiere el algoritmo (el técnico la eligió)?
  bool get isCustom => ordered.isNotEmpty && ordered.first.id != suggestedFirstId;

  /// Las visitas que se pueden mirar en el mapa: la que va En camino o En sitio y las que faltan.
  /// Sin la activa, la última visita en camino dejaría el mapa diciendo que ya no queda ninguna.
  List<Visit> get stops => [...active, ...ordered];

  /// Los puntos por los que pasa la ruta: de donde sale (si se sabe) y cada visita por hacer que
  /// tiene ubicación, en orden.
  List<GeoPoint> get stopPoints => [
        if (start != null) start!,
        for (final v in ordered)
          if (pointOf(v) != null) pointOf(v)!,
      ];

  /// Los km desde el punto anterior hasta la visita [i] de [ordered]. Si ya se tiene la ruta por
  /// calles, esos km; si no, la distancia en línea recta.
  double? legKm(int i, RoutePath? path) {
    final legs = path?.legsKm;
    if (legs != null) {
      final leg = start == null ? i - 1 : i; // sin punto de salida, la primera visita no tiene tramo
      if (leg >= 0 && leg < legs.length) return legs[leg];
    }
    return legsKm[i];
  }

  /// Los minutos manejando hasta la visita [i] de [ordered], si ya se tiene la ruta por calles.
  /// Sin ella no se inventa un tiempo: solo la distancia recta sirve para comparar, no para estimar.
  int? legMinutes(int i, RoutePath? path) {
    final legs = path?.legsMin;
    if (legs == null) return null;
    final leg = start == null ? i - 1 : i;
    return leg >= 0 && leg < legs.length ? legs[leg].ceil() : null;
  }
}

/// Ordena [pending] con el vecino más cercano. Empieza por [firstId] si se eligió una; si no,
/// por la más cercana a [start]; si tampoco hay punto de salida, por la primera de la lista.
/// Las visitas sin ubicación van al final, en el orden en que llegaron.
List<Visit> nearestNeighborOrder(List<Visit> pending, {GeoPoint? start, int? firstId}) {
  final located = [for (final v in pending) if (pointOf(v) != null) v];
  final unlocated = [for (final v in pending) if (pointOf(v) == null) v];
  final out = <Visit>[];

  Visit nearestTo(GeoPoint from, List<Visit> among) =>
      among.reduce((a, b) => distanceKm(from, pointOf(a)!) <= distanceKm(from, pointOf(b)!) ? a : b);

  Visit? current;
  if (firstId != null) current = located.where((v) => v.id == firstId).firstOrNull;
  current ??= located.isEmpty ? null : (start == null ? located.first : nearestTo(start, located));

  while (current != null) {
    out.add(current);
    located.remove(current);
    current = located.isEmpty ? null : nearestTo(pointOf(current)!, located);
  }
  return [...out, ...unlocated];
}

/// El orden sugerido del día: primero las visitas con hora, de la más temprana a la más tarde, y
/// después las de «durante el día», de cercana en cercana. Si el técnico eligió con cuál empezar
/// ([firstId]), esa va primero y las demás conservan su orden.
List<Visit> dayOrder(List<Visit> pending, {GeoPoint? start, int? firstId}) {
  final first = firstId == null ? null : pending.where((v) => v.id == firstId).firstOrNull;
  final rest = [for (final v in pending) if (v.id != first?.id) v];
  final timed = [for (final v in rest) if (v.scheduledAt != null) v]
    ..sort((a, b) => a.scheduledAt!.compareTo(b.scheduledAt!));
  final anyTime = [for (final v in rest) if (v.scheduledAt == null) v];
  final fixed = [if (first != null) first, ...timed];
  final from = fixed.map(pointOf).nonNulls.lastOrNull ?? start; // de donde termina la última con hora
  return [...fixed, ...nearestNeighborOrder(anyTime, start: from)];
}

/// Arma la ruta a partir de las visitas ya con su estado (`applyEvents`). Las cerradas no entran
/// en el cálculo; el punto de salida es la visita activa, la última que se cerró o la oficina.
/// Las visitas que solo acompaña nunca son la activa: las marca su responsable.
RoutePlan planRoute(List<Visit> visits, {GeoPoint? office, int? firstId}) {
  bool isActive(Visit v) => v.responsible && (v.status == VisitStatus.enRoute || v.status == VisitStatus.onSite);
  final active = [for (final v in visits) if (isActive(v)) v];
  final done = [for (final v in visits) if (v.status == VisitStatus.done) v];
  final pending = [for (final v in visits) if (v.status != VisitStatus.done && !isActive(v)) v];

  GeoPoint? start;
  if (active.isNotEmpty) {
    start = pointOf(active.first);
  } else if (done.isNotEmpty) {
    start = pointOf(done.reduce((a, b) => (b.arrivedAt ?? DateTime(0)).isAfter(a.arrivedAt ?? DateTime(0)) ? b : a));
  }
  start ??= office;

  final ordered = dayOrder(pending, start: start, firstId: firstId);
  final suggested = dayOrder(pending, start: start);

  final legs = <double?>[];
  GeoPoint? from = start;
  for (final v in ordered) {
    final p = pointOf(v);
    legs.add(from == null || p == null ? null : distanceKm(from, p));
    from = p ?? from;
  }

  return RoutePlan(
    active: active,
    ordered: ordered,
    done: done,
    start: start,
    legsKm: legs,
    suggestedFirstId: suggested.isEmpty ? null : suggested.first.id,
  );
}

/// Los km en línea recta desde el punto anterior hasta [visit]: la última visita que se cerró antes
/// de llegar a esta o, si es la primera del día, la oficina. Con esto se calcula la espera de "No
/// me abren" aunque el técnico haya cambiado el orden de la ruta. Es la distancia recta a propósito:
/// no cambia mientras corre la cuenta regresiva ni depende de tener señal. null si falta alguna
/// ubicación (entonces se usa el dato del servidor).
double? straightKmFromPrevious(Visit visit, List<Visit> visits, GeoPoint? office) {
  final here = pointOf(visit);
  if (here == null) return null;
  final arrived = visit.arrivedAt;
  Visit? previous;
  for (final v in visits) {
    if (v.id == visit.id || v.status != VisitStatus.done) continue;
    final t = v.arrivedAt;
    if (arrived != null && t != null && !t.isBefore(arrived)) continue; // se cerró después de llegar a esta
    final latest = previous?.arrivedAt;
    if (previous == null || (t != null && (latest == null || t.isAfter(latest)))) previous = v;
  }
  final from = previous == null ? office : pointOf(previous);
  return from == null ? null : distanceKm(from, here);
}
