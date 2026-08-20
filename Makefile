# Harmonia — tâches de développement.
#
# Ces cibles fonctionnent avec les seuls Command Line Tools d'Xcode ; elles
# servent d'intégration continue légère. La compilation de l'application
# elle-même requiert Xcode complet (voir README.md).

.PHONY: help check typecheck test lint-strings project icon sample-library clean

help:
	@echo "Cibles disponibles :"
	@echo "  make check      — typage + tests + localisation + projet"
	@echo "  make typecheck  — analyse de typage de tout le code"
	@echo "  make test       — exécute la suite de tests"
	@echo "  make lint-strings — vérifie les trois catalogues de traduction"
	@echo "  make project    — régénère Harmonia.xcodeproj"
	@echo "  make icon       — régénère l'icône de l'application"
	@echo "  make sample-library — génère une petite bibliothèque de démonstration"
	@echo "  make clean      — supprime les artefacts de compilation"

check: typecheck test lint-strings
	@swift Scripts/verify-project.swift .

typecheck:
	@Scripts/typecheck.sh

test:
	@Scripts/run-tests.sh $(FILTER)

lint-strings:
	@bash Scripts/check-localization.sh

project:
	@python3 Scripts/generate-xcodeproj.py
	@swift Scripts/verify-project.swift .

icon:
	@swift Scripts/make-icon.swift Support/Assets.xcassets

sample-library:
	@swift Scripts/make-sample-library.swift ~/Music/Harmonia-Demo

clean:
	@rm -rf .build build DerivedData
	@echo "Artefacts supprimés."
