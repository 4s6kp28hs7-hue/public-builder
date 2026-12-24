"""Stand-in for requests: Python in Idle Pro has no network of its own. MarkItDown needs the names to exist."""


class Response:
    pass


class RequestException(IOError):
    pass


class Session:
    def __init__(self):
        self.headers = {}

    def get(self, url, **k):
        raise RequestException("MarkItDown in Idle Pro converts files: download the page first, then convert it.")


def get(url, **k):
    return Session().get(url)
