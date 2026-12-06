fix(fork): run fossa scanning only on the upstream repository

FOSSA scanning reads secrets.FOSSA_API_KEY, which only the upstream
repository has. Every push to the fork's main has failed with "Input
required and not supplied: api-key". Skip the job on any other
repository.
