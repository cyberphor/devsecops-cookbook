# Deploy a Local Container Registry Using Docker

## Ingredients

* [Install Docker](../setup/README.md#install-docker)
* [Install Skopeo](https://github.com/containers/skopeo/blob/main/install.md)

## Assumptions

This recipe assumes the following:

* Docker can download the registry image
* Port `5001` is available on localhost
* The registry will be used only in a trusted local environment
* You have OpenSSL and curl installed
* You can download the sample image from Docker Hub

## Recipe

**Step 1.** Create a directory for the registry files.

```bash
mkdir -p certs
```

**Step 2.** Create a private key and certificate for the registry. The certificate covers the local and container network names.

```bash
openssl req -x509 -nodes -days 30 -newkey rsa:4096 \
  -out certs/ca.crt -keyout registry.key \
  -subj "/CN=deployment-registry.test" \
  -addext "subjectAltName=DNS:deployment-registry.test,DNS:demo-registry,DNS:localhost"
```

**Step 3.** Create a Docker network for the registry and its clients.

```bash
docker network create registry-net
```

**Step 4.** Start the registry on the Docker network. The registry uses TLS without authentication. Other containers on this network can read and write images.

```bash
docker run -d --name deployment-registry --network registry-net \
  --network-alias deployment-registry.test \
  -p 127.0.0.1:5001:5000 \
  -v "$PWD/certs/ca.crt:/certs/domain.crt:ro" \
  -v "$PWD/registry.key:/certs/domain.key:ro" \
  -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/domain.crt \
  -e REGISTRY_HTTP_TLS_KEY=/certs/domain.key \
  registry:3
```

Keep the registry running while a recipe uses it. Other recipes refer to the certificate as `../recipe-19/certs/ca.crt`.

**Step 5.** Verify the registry from the host.

```bash
curl --cacert certs/ca.crt https://localhost:5001/v2/
```

**Step 6.** Pull a sample image.

```bash
skopeo copy docker://docker.io/library/alpine:3.21 dir:sample-image
```

**Step 7.** Push the image to the registry. Skopeo uses the certificate in `certs` to verify the registry.

```bash
skopeo copy --dest-cert-dir certs --digestfile digest.txt \
  dir:sample-image docker://localhost:5001/alpine:3.21
```

**Step 8.** Pull the image from the registry into a different directory.

```bash
skopeo copy --src-cert-dir certs \
  docker://localhost:5001/alpine:3.21 dir:sample-pull
```

**Step 9.** Check the registry catalog for `alpine`.

```bash
curl --cacert certs/ca.crt https://localhost:5001/v2/_catalog
```

For containers on `registry-net`, use `deployment-registry.test:5000` as the registry address. Configure the container runtime to trust `certs/ca.crt`.

## Cleaning Up

If another recipe still uses the registry, leave it running.

**Step 1.** Remove the registry and its anonymous storage volume. The `-v` option deletes images stored in the registry.

```bash
docker rm -fv deployment-registry
```

**Step 2.** Remove the Docker network.

```bash
docker network rm registry-net
```

**Step 3.** Delete the local image files and certificate.

```bash
rm -rf sample-image sample-pull
rm digest.txt certs/ca.crt registry.key
```
