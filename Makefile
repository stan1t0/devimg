ENGINE ?= docker
IMAGE  ?= ghcr.io/stan1t0/devimg
TAG    ?= local

.PHONY: build test test-firewall shell lint

build:
	$(ENGINE) build -t $(IMAGE):$(TAG) .

test:
	test/label.sh $(ENGINE) $(IMAGE):$(TAG)
	$(ENGINE) run --rm -v $(CURDIR)/test:/tmp/devimg-test:ro $(IMAGE):$(TAG) /tmp/devimg-test/smoke.sh

test-firewall:
	$(ENGINE) run --rm --cap-add NET_ADMIN --cap-add NET_RAW \
		-v $(CURDIR)/test:/tmp/devimg-test:ro $(IMAGE):$(TAG) /tmp/devimg-test/firewall.sh

shell:
	$(ENGINE) run --rm -it -v $(CURDIR):/workspaces/devimg -w /workspaces/devimg $(IMAGE):$(TAG)

lint:
	$(ENGINE) run --rm -i hadolint/hadolint < Dockerfile || true
