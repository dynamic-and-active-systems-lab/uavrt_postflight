# Build the user guide.  `make` for the PDF, `make figures` to regenerate the
# plots from the flight logs first, `make clean` to remove LaTeX droppings.
#
# The pulse logs live outside this repository, under FLIGHT_TESTING_DATA. If
# yours are elsewhere, pass them through:  make figures LOGS="day5.csv day8.csv"

PYTHON ?= ../python/.venv/bin/python
LOGS   ?=

pulseplotter-guide.pdf: pulseplotter-guide.tex $(wildcard figures/*)
	latexmk -pdf -interaction=nonstopmode -halt-on-error $<

# The field-review prototype report (fieldreview-prototype.tex) is in the
# private repository uavrt_postflight_old: it shows real tag and animal
# positions. `make fieldreview-figures` still reruns its validation here,
# given the private positions file (../python/known_positions.py).

.PHONY: figures screenshots fieldreview-figures clean all
all: figures screenshots pulseplotter-guide.pdf fieldreview-figures

figures:
	$(PYTHON) make_figures.py $(LOGS)

fieldreview-figures:
	$(PYTHON) ../python/validate_fieldreview.py

# macOS only, and needs Screen Recording permission. See make_screenshots.py.
screenshots:
	$(PYTHON) make_screenshots.py

clean:
	latexmk -C
