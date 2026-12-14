[![add-on registry](https://img.shields.io/badge/DDEV-Add--on_Registry-blue)](https://addons.ddev.com)
[![tests](https://github.com/mdeboer/ddev-mysqlsh/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/mdeboer/ddev-mysqlsh/actions/workflows/tests.yml?query=branch%3Amain)
[![last commit](https://img.shields.io/github/last-commit/mdeboer/ddev-mysqlsh)](https://github.com/mdeboer/ddev-mysqlsh/commits)
[![release](https://img.shields.io/github/v/release/mdeboer/ddev-mysqlsh)](https://github.com/mdeboer/ddev-mysqlsh/releases/latest)

# DDEV Mysqlsh

## Overview

This add-on integrates Mysqlsh into your [DDEV](https://ddev.com/) project.

## Installation

```bash
ddev add-on get mdeboer/ddev-mysqlsh
ddev restart
```

After installation, make sure to commit the `.ddev` directory to version control.

## Usage

| Command | Description |
| ------- | ----------- |
| `ddev describe` | View service status and used ports for Mysqlsh |
| `ddev logs -s mysqlsh` | Check Mysqlsh logs |
| `ddev ssh -s mysqlsh` | Open a shell in the Mysqlsh container |

## Advanced Customization

To change the Docker image:

```bash
ddev dotenv set .ddev/.env.mysqlsh --mysqlsh-docker-image="ddev/ddev-utilities:latest"
ddev add-on get mdeboer/ddev-mysqlsh
ddev restart
```

Make sure to commit the `.ddev/.env.mysqlsh` file to version control.

All customization options (use with caution):

| Variable | Flag | Default |
| -------- | ---- | ------- |
| `MYSQLSH_DOCKER_IMAGE` | `--mysqlsh-docker-image` | `ddev/ddev-utilities:latest` |

## Credits

**Contributed and maintained by [@mdeboer](https://github.com/mdeboer)**
