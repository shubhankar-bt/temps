import java.time.Duration;
import java.nio.file.*;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.data.redis.RedisAutoConfiguration;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;

// Only run inside the isolated tests/live.py harness, never against a real cluster.
@Import(RedisAutoConfiguration.class)
class ClientSmoke {
    public static void main(String[] args) throws Exception {
        if (!"isolated-uat".equals(System.getenv("FC_HA_NAMESPACE"))) throw new IllegalStateException();
        try (var context = SpringApplication.run(ClientSmoke.class,
                "--spring.config.location=file:./app/application-redis-ha.yml",
                "--spring.main.web-application-type=none","--spring.main.banner-mode=off")) {
            var ops = context.getBean(StringRedisTemplate.class).opsForValue();
            if (!"existing".equals(ops.get("test:session"))) throw new IllegalStateException("Snapshot read");
            ops.set("test:spring", "alive", Duration.ofMinutes(5));
            Files.createFile(Path.of(args[0]));
            for (int i=0; i<90 && !Files.exists(Path.of(args[1])); i++) Thread.sleep(1000);
            if (!Files.exists(Path.of(args[1]))) throw new IllegalStateException("No failover signal");
            for (int i=0; i<10; i++) {
                try {
                    if (!"alive".equals(ops.get("test:spring"))) throw new IllegalStateException("Missing key");
                    ops.set("test:after", "ok", Duration.ofMinutes(1));
                    System.out.println("Spring Boot read/write before and after failover PASS");
                    return;
                } catch (org.springframework.dao.DataAccessException e) {
                    if (i==9) throw e;
                    Thread.sleep(1000);
                }
            }
        }
    }
}
