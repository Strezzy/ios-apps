FROM python:3.13-alpine
RUN addgroup -S pixli && adduser -S -G pixli pixli && mkdir /data && chown pixli:pixli /data
WORKDIR /app
COPY --chown=pixli:pixli mailbox.py /app/mailbox.py
USER pixli
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 PIXLI_BIND=0.0.0.0 PIXLI_PORT=8080 PIXLI_DB=/data/mailbox.sqlite3
EXPOSE 8080
VOLUME /data
CMD ["python3", "/app/mailbox.py"]
