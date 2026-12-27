"""Google TV simulada para las pruebas. Escribe el código y lo que recibe en /tmp/mock_tv."""
import hashlib, os, socket, threading, time
from cryptography import x509
from cryptography.hazmat.primitives import serialization
from OpenSSL import SSL, crypto
from google.protobuf.internal.decoder import _DecodeVarint
from google.protobuf.internal.encoder import _VarintBytes
from androidtvremote2.certificate_generator import generate_selfsigned_cert
from androidtvremote2.polo_pb2 import Options, OuterMessage
from androidtvremote2.remotemessage_pb2 import RemoteMessage

DIR = "/tmp/mock_tv"
os.makedirs(DIR, exist_ok=True)
CERT, KEY = generate_selfsigned_cert("mock-tv")
paired = set()


def event(text):
    print(text, flush=True)
    with open(f"{DIR}/events.txt", "a", encoding="utf-8") as f:
        f.write(text + "\n")


def digest(cert):
    return cert.digest("sha256")


def numbers(cert):
    n = cert.public_key().public_numbers()
    return b"".join(v.to_bytes((v.bit_length() + 7) // 8, "big") for v in (n.n, n.e))


class Link:
    def __init__(self, tls):
        self.tls, self.buffer = tls, b""

    def send(self, message):
        data = message.SerializeToString()
        self.tls.sendall(_VarintBytes(len(data)) + data)

    def receive(self, kind):
        while True:
            try:
                size, start = _DecodeVarint(self.buffer, 0)
                if len(self.buffer) >= start + size:
                    message = kind()
                    message.ParseFromString(self.buffer[start:start + size])
                    self.buffer = self.buffer[start + size:]
                    return message
            except IndexError:
                pass
            self.buffer += self.tls.recv(65536)


def pairing(link, client):
    def reply(field, **values):
        message = OuterMessage(protocol_version=2, status=200)
        getattr(message, field).SetInParent()
        for key, value in values.items():
            setattr(getattr(message, field), key, value)
        return message

    request = link.receive(OuterMessage)
    assert request.pairing_request.service_name == "atvremote", request
    link.send(reply("pairing_request_ack", server_name="mock"))
    options = link.receive(OuterMessage).options
    assert options.preferred_role == 1 and options.input_encodings[0].symbol_length == 6, options
    answer = reply("options", preferred_role=2)
    answer.options.output_encodings.add(type=Options.Encoding.ENCODING_TYPE_HEXADECIMAL, symbol_length=6)
    link.send(answer)
    config = link.receive(OuterMessage).configuration
    assert config.client_role == 1 and config.encoding.type == 3, config
    nonce = os.urandom(2)
    secret = hashlib.sha256(numbers(client.to_cryptography())
                            + numbers(x509.load_pem_x509_certificate(CERT)) + nonce).digest()
    with open(f"{DIR}/code.txt", "w") as f:
        f.write((secret[:1] + nonce).hex().upper())
    link.send(reply("configuration_ack"))
    if link.receive(OuterMessage).secret.secret != secret:
        link.send(OuterMessage(protocol_version=2, status=402))
        return
    paired.add(digest(client))
    event("paired")
    link.send(reply("secret_ack", secret=secret))


def remote(link, client):
    hello = RemoteMessage()
    hello.remote_configure.code1 = 639
    hello.remote_configure.device_info.model = "Mock TV"
    link.send(hello)
    assert link.receive(RemoteMessage).remote_configure.code1 & 2
    active = RemoteMessage()
    active.remote_set_active.SetInParent()
    link.send(active)
    assert link.receive(RemoteMessage).remote_set_active.active & 2
    start = RemoteMessage()
    start.remote_start.started = True
    link.send(start)
    volume = RemoteMessage()
    volume.remote_set_volume_level.volume_max = 100
    volume.remote_set_volume_level.volume_level = 18
    link.send(volume)
    focus = RemoteMessage()
    focus.remote_ime_key_inject.app_info.counter = 7
    focus.remote_ime_key_inject.text_field_status.counter_field = 9
    link.send(focus)
    ping = RemoteMessage()
    ping.remote_ping_request.val1 = 42
    link.send(ping)
    while True:
        m = link.receive(RemoteMessage)
        if m.HasField("remote_key_inject"):
            event(f"key {m.remote_key_inject.key_code} {m.remote_key_inject.direction}")
            if m.remote_key_inject.key_code == 178:
                return
        elif m.HasField("remote_ime_batch_edit"):
            e = m.remote_ime_batch_edit
            event(f"text {e.ime_counter} {e.field_counter} {e.edit_info[0].text_field_status.value}")
        elif m.HasField("remote_app_link_launch_request"):
            event(f"link {m.remote_app_link_launch_request.app_link}")
        elif m.HasField("remote_ping_response"):
            event(f"pong {m.remote_ping_response.val1}")


def serve(port, handler, only_paired):
    context = SSL.Context(SSL.TLS_SERVER_METHOD)
    context.use_certificate(crypto.load_certificate(crypto.FILETYPE_PEM, CERT))
    context.use_privatekey(crypto.load_privatekey(crypto.FILETYPE_PEM, KEY))
    context.set_verify(SSL.VERIFY_PEER | SSL.VERIFY_FAIL_IF_NO_PEER_CERT,
                       lambda _c, cert, _e, _d, _ok: not only_paired or digest(cert) in paired)
    context.set_session_cache_mode(SSL.SESS_CACHE_OFF)
    listener = socket.socket()
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", port))
    listener.listen()

    def client(raw):
        tls = SSL.Connection(context, raw)
        tls.set_accept_state()
        try:
            tls.do_handshake()
            handler(Link(tls), tls.get_peer_certificate())
            tls.shutdown()
        except Exception as error:
            print(port, type(error).__name__, error, flush=True)
        finally:
            time.sleep(0.1)
            raw.close()

    while True:
        raw, _ = listener.accept()
        threading.Thread(target=client, args=(raw,), daemon=True).start()


if __name__ == "__main__":
    open(f"{DIR}/events.txt", "w").close()
    threading.Thread(target=serve, args=(16467, pairing, False), daemon=True).start()
    print("listo", flush=True)
    serve(16466, remote, True)
