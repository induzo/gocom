package valkeydempotency

import (
	"context"
	"fmt"
	"log"
	"testing"

	"github.com/ory/dockertest/v4"
	"github.com/valkey-io/valkey-go"
	"go.uber.org/goleak"
)

var testValkeyPortHost string

func TestMain(m *testing.M) {
	// Wrap removes the containers once the tests are done, even on a hang or an interrupt
	goleak.VerifyTestMain(dockertest.Wrap(context.Background(), func() int {
		if err := setupValkey(context.Background()); err != nil {
			log.Printf("could not set up valkey: %s", err)

			return 1
		}

		return m.Run()
	}))
}

func setupValkey(ctx context.Context) error {
	pool, err := dockertest.NewPool(ctx, "")
	if err != nil {
		return fmt.Errorf("could not construct pool: %w", err)
	}

	resource, err := pool.Run(ctx, "valkey/valkey", dockertest.WithTag("8"))
	if err != nil {
		return fmt.Errorf("could not start resource: %w", err)
	}

	testValkeyPortHost = resource.GetHostPort("6379/tcp")

	// retry, because the application in the container might not be ready to accept connections yet
	if err := pool.Retry(ctx, 0, func() error {
		client, err := valkey.NewClient(
			valkey.ClientOption{InitAddress: []string{testValkeyPortHost}},
		)
		if err != nil {
			return fmt.Errorf("could not connect to valkey: %w", err)
		}

		client.Close()

		return nil
	}); err != nil {
		return fmt.Errorf("could not connect to valkey container: %w", err)
	}

	return nil
}
