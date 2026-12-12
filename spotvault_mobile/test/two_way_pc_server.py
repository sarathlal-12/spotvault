"""The real PC sync server (src/phone_sync.py) on a temporary music folder, for
test/two_way_sync_test.dart. Prints "PORT <n>" then serves until killed.

    python test/two_way_pc_server.py <music folder>
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "..", "src"))
import phone_sync  # noqa: E402

master = os.path.realpath(sys.argv[1])
playlists = [{"folder": "Hindi", "title": "Hindi", "img_path": ""}]


class Engine:
    """Just what /api/upload needs from engine.py."""

    def add_local_playlist(self, name):
        folder = name.strip()
        os.makedirs(os.path.join(master, folder), exist_ok=True)
        item = {"folder": folder, "title": folder, "img_path": ""}
        playlists.append(item)
        return item, None

    def _save_config(self):
        pass


sync = phone_sync.PhoneSyncServer(lambda: (master, playlists), lambda: "123456")
sync.engine = Engine()
httpd = phone_sync._Server(("127.0.0.1", 0), phone_sync._Handler)
httpd.sync = sync
print(f"PORT {httpd.server_address[1]}", flush=True)
httpd.serve_forever()
