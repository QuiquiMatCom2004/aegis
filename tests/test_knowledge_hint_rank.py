"""El parche de ranking del hint (aegis 2.22.0, esta server).

El hint no puntúa por coincidencias solo en el cuerpo, exige coseno >= 0.45 a
los aciertos puramente semánticos y deja la búsqueda explícita sin cambios.

Estos tests fallan sin el port (el parámetro ``hint_mode`` no existe y el
cuerpo sí puntúa) y pasan con él.
"""

from aegis.knowledge.embed import unit
from aegis.knowledge.search import Index

from .knowledge_samples import mem


def test_a_hint_does_not_score_on_body_only_matches():
    """(a) Un hint no puntúa por coincidencias solo en el cuerpo.

    ``deploy-host`` solo tiene "deploy" en el cuerpo; su nombre y su
    descripción no lo tienen, así que en hint_mode no debe aparecer.
    """
    ix = Index(
        [
            mem(
                "server-b",
                "the bot runs on host b",
                body="deploy the bot on host b",
            ),
            mem("notes", "deploy mentioned once"),
        ]
    )
    hits = {h.name for h in ix.rank("deploy", "memory", hint_mode=True)}
    assert hits == {"notes"}, hits


def test_a_semantic_hit_below_045_does_not_hint():
    """(b) Un resultado puramente semántico con coseno < 0.45 no aparece en hints.

    ``garden`` no coincide por BM25 con "deploy", y su vector tiene coseno
    0.3 con la consulta, por debajo del suelo de 0.45: no debe hintetear.
    """
    qv = unit([1.0, 0.0, 0.0, 0.0, 0.0, 0.0])
    vectors = {
        "deploy-bot": unit([1.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
        "garden": unit([0.3, 0.953939, 0.0, 0.0, 0.0, 0.0]),
    }
    ix = Index(
        [
            mem("deploy-bot", "Deploy the chat bot"),
            mem("garden", "Water the tomatoes in the garden"),
        ],
        vectors=vectors,
    )
    hits = {
        h.name for h in ix.rank("deploy", "memory", 5, hint_mode=True, query_vector=qv)
    }
    assert hits == {"deploy-bot"}, hits


def test_explicit_search_keeps_low_cosine_hits():
    """(c) La búsqueda explícita no cambia: el coseno bajo sigue contando.

    Sin ``hint_mode`` no hay suelo de coseno, así que ``garden`` (coseno 0.3)
    entra por la fusión como antes del parche.
    """
    qv = unit([1.0, 0.0, 0.0, 0.0, 0.0, 0.0])
    vectors = {
        "deploy-bot": unit([1.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
        "garden": unit([0.3, 0.953939, 0.0, 0.0, 0.0, 0.0]),
    }
    ix = Index(
        [
            mem("deploy-bot", "Deploy the chat bot"),
            mem("garden", "Water the tomatoes in the garden"),
        ],
        vectors=vectors,
    )
    hits = {h.name for h in ix.rank("deploy", "memory", 5, query_vector=qv)}
    assert hits == {"deploy-bot", "garden"}, hits


def test_allowed_and_cosine_floor_together():
    """allowed y el suelo de coseno del modo hint actúan juntos.

    ``alpha`` pasa el filtro allowed y su coseno (1.0) supera el suelo: aparece.
    ``beta`` pasa allowed pero su coseno (0.3) está bajo el suelo: no aparece.
    ``gamma`` no pasa allowed aunque su coseno (1.0) es alto: no aparece.
    """
    qv = unit([1.0, 0.0, 0.0, 0.0, 0.0, 0.0])
    vectors = {
        "alpha": unit([1.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
        "beta": unit([0.3, 0.953939, 0.0, 0.0, 0.0, 0.0]),
        "gamma": unit([1.0, 0.0, 0.0, 0.0, 0.0, 0.0]),
    }
    ix = Index(
        [
            mem("alpha", "Deploy the chat bot"),
            mem("beta", "Water the tomatoes"),
            mem("gamma", "Alpha beta gamma deploy"),
        ],
        vectors=vectors,
    )

    def allowed(kind: str, name: str) -> bool:
        return name in ("alpha", "beta")

    hits = {
        h.name
        for h in ix.rank(
            "deploy", "memory", 5, hint_mode=True, query_vector=qv, allowed=allowed
        )
    }
    assert hits == {"alpha"}, hits
