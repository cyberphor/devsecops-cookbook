# ---------------------------------------------------------
# Set the default target.
# ---------------------------------------------------------

.DEFAULT_GOAL ?=

# ---------------------------------------------------------
# Clean
# ---------------------------------------------------------

.PHONY: clean
.SILENT: clean

clean:
	docker image rm harbor-env-dockerfile-review:0.1.0 
	rm -rf benchmarks
	rm -rf jobs
	rm -rf skills
