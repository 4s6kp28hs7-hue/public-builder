"""Stand-in: python-pptx uses it only to create charts."""


class Workbook:
    def __init__(self, *a, **k):
        raise NotImplementedError("Charts can't be created here.")
