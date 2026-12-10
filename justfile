root_dir := justfile_directory()
py_dir := root_dir / 'python-wrapper'

py-sync:
    cd python-wrapper && uv sync --group dev --group docs --group notebook --extra pandas --extra neo4j --extra gds --extra snowflake

# check the release version is unpublished and main's CI is green
# example: just prerelease
prerelease:
    uv run --no-project python scripts/release/prerelease.py

# bump the version and reset the changelog after a release (default: minor bump)
# examples:
#   just postrelease          # 1.5.0 -> 1.6.0
#   just postrelease patch    # 1.5.0 -> 1.5.1
#   just postrelease major    # 1.5.0 -> 2.0.0
postrelease part="minor":
    uv run --no-project python scripts/release/postrelease.py --part {{part}}

# after the Release workflow has published to PyPI: verify the version is live,
# sync the 1.x branch, bump the version, reset the changelog, and open the
# post-release PR. Prints a paste-ready Slack announcement.
# examples:
#   just release-finalize          # 1.5.0 -> 1.6.0
release-finalize part="minor":
    uv run --no-project python scripts/release/finalize.py --part {{part}}

style: py-style js-style

py-style:
    just py-sync
    ./scripts/makestyle.sh && ./scripts/checkstyle.sh

# Run Python style checks (ruff + mypy) against a pinned `graphdatascience` version, so
# the v1/v2 compat surface in _gds_compat is type-checked under that version. mypy is
# scoped to `src` because the test helpers import v2-only modules (covered by the default
# v2 gate); ruff runs on the whole tree as usual. Pass `latest` to install the newest
# client instead of a pin.
# examples: just py-style-gds 1.22 / just py-style-gds latest
py-style-gds version="latest":
    #!/usr/bin/env bash
    set -e
    just py-sync
    if [ "{{version}}" = "latest" ]; then
        uv pip install --python python-wrapper/.venv/bin/python --upgrade graphdatascience
    else
        uv pip install --python python-wrapper/.venv/bin/python "graphdatascience=={{version}}"
    fi
    # UV_NO_SYNC stops `uv run` inside the style scripts from re-syncing (which would
    # revert the pin back to the latest GDS).
    UV_NO_SYNC=1 ./scripts/makestyle.sh
    UV_NO_SYNC=1 MYPY_TARGETS=python-wrapper/src ./scripts/checkstyle.sh

py-test:
    just js-build
    cd python-wrapper && uv sync --all-extras --group dev
    cd python-wrapper && uv run --group dev pytest

# install a specific GDS client version (or `latest`) and run the GDS integration tests (used by CI)
# examples: just py-ci-test-gds 1.22 / just py-ci-test-gds latest
py-ci-test-gds gds_version:
    #!/usr/bin/env bash
    set -e
    cd {{py_dir}}
    uv sync --group dev --extra pandas --extra neo4j --extra gds
    if [ "{{gds_version}}" = "latest" ]; then
        uv pip install --upgrade graphdatascience
    else
        uv pip install "graphdatascience=={{gds_version}}"
    fi
    uv run pytest tests/ --only-neo4j-and-gds

py-test-gds:
    #!/usr/bin/env bash
    set -e
    ENV_DIR="{{root_dir}}/test-envs/neo4j-gds"
    trap "cd $ENV_DIR && docker compose down" EXIT
    cd $ENV_DIR && docker compose up -d
    cd {{py_dir}} && \
    NEO4J_URI=bolt://localhost:7687 \
    NEO4J_USERNAME=neo4j \
    NEO4J_PASSWORD=password \
    NEO4J_DB=neo4j \
    uv run --group dev --extra gds pytest tests --only-neo4j-and-gds


# this expects the local compose setup to be running.
py-test-gds-sessions filter="":
    #!/usr/bin/env bash
    cd python-wrapper && \
    GDS_SESSION_URI=bolt://localhost:7688 \
    NEO4J_URI=bolt://localhost:7687 \
    NEO4J_USERNAME=neo4j \
    NEO4J_PASSWORD=password \
    uv run --group dev --extra gds pytest tests --only-neo4j-and-gds {{ if filter != "" { "-k '" + filter + "'" } else { "" } }}

local-neo4j-setup:
    #!/usr/bin/env bash
    set -e
    ENV_DIR="test-envs/neo4j-gds"
    cd $ENV_DIR && docker compose up -d

local-neo4j-teardown:
    #!/usr/bin/env bash
    set -e
    ENV_DIR="test-envs/neo4j-gds"
    cd $ENV_DIR && docker compose down

js-dev:
    cd js-applet && yarn && yarn dev

js-test:
    cd js-applet && yarn && yarn test

js-rebuild:
    ./scripts/clean_js_applet.sh && ./scripts/build_js_applet.sh

js-build:
    ./scripts/build_js_applet.sh

js-style:
    cd js-applet && yarn && yarn lint:fix && yarn format
    cd js-applet && yarn && yarn lint && yarn format:check

streamlit:
    ./scripts/run_streamlit_example.sh

marimo:
    #!/usr/bin/env bash
    set -e
    cd {{py_dir}} && uv run marimo run {{root_dir}}/examples/marimo-example.py

marimo-edit:
    #!/usr/bin/env bash
    set -e
    cd {{py_dir}} && uv run marimo edit {{root_dir}}/examples/marimo-example.py

# open the example notebooks in JupyterLab in your browser (Ctrl-C to stop the server)
jupyter:
    #!/usr/bin/env bash
    set -e
    cd {{py_dir}} && uv run --group dev --group notebook jupyter lab {{root_dir}}/examples

ref-docs:
    ./scripts/render_antora_docs.sh

api-docs:
    ./scripts/render_host_api_docs.sh

# Render the full documentation locally: the Sphinx API reference and the
# Antora manual, with the manual's links pointing at the locally served API
# docs. Manual -> http://localhost:8000 ; API reference -> http://localhost:9000
# The API reference renders notebooks with pandoc from the pinned `pandoc/core`
# container image, so Docker is required (see scripts/sphinx_container_pandoc.py).
# Press Ctrl-C to stop both servers.
render-docs:
    ./scripts/render_docs.sh

# Regenerate the documentation images (README, getting-started guide and
# tutorial notebooks) as widget screenshots in a headless browser. The graphs are
# built without a database. Optionally restrict to named images:
# `just generate-docs-images getting-started-widget`
generate-docs-images *names:
    #!/usr/bin/env bash
    set -e
    cd {{py_dir}} && uv sync --group dev --group notebook
    cd {{py_dir}} && uv run --group dev --group notebook python {{root_dir}}/scripts/regenerate_docs_images.py {{names}}

# Regenerate the stored outputs of the example notebooks: the static PNG preview a graph
# commits next to its widget. Needs Chrome (or `uv run playwright install chromium`) and,
# for the database examples, NEO4J_URI — see `just local-neo4j-setup`.
regenerate-notebook-outputs *names:
    #!/usr/bin/env bash
    set -e
    cd {{py_dir}} && uv sync --all-extras --group dev --group notebook
    cd {{py_dir}} && uv run --all-extras --group dev --group notebook python {{root_dir}}/scripts/regenerate_notebook_outputs.py {{names}}
