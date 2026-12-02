// One's bug relay (not built yet: the tests in ../test come first).
export const LIMITS = { maxBytes: 16384, perInstallPerDay: 5, perIpPerDay: 10, allPerDay: 200 };

export default {
  async fetch() {
    return new Response("not built yet", { status: 501 });
  },
};
