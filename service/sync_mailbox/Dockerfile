FROM python:3.13-slim-bookworm

WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY easy_mailbox.py .

ENTRYPOINT ["python", "/app/easy_mailbox.py", "--database", "/data/mailbox.sqlite3"]
CMD ["serve", "--host", "0.0.0.0"]
