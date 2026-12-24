package acme.app;

public class JUtil {
    public static void ping() {
    }

    static class Sub extends Base {
        void go() {
            // Inherited: Java cannot call a Kotlin top-level function by its bare name.
            shared();
        }
    }
}
